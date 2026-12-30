#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import UIKit
import RipulCmsUI

/// The settings of what is picked, over the foot of an iPhone's screen.
///
/// It is not one of iOS's sheets. The page behind one of those goes grey and takes no taps as soon as
/// the keyboard is up, whatever is asked for, and the page is what is being changed.
struct SiteFootPanel: View {
    @ObservedObject var workspace: SiteWorkspace
    let tool: any SiteTool
    let isTyping: Bool
    let close: () -> Void

    @State private var isTall = false
    /// Between the top of the screen and its foot, or the keyboard.
    @State private var room: CGFloat = 0
    /// What the screen's own foot takes, which the settings go down behind.
    @State private var foot: CGFloat = 0
    @GestureState private var pull: CGFloat = 0

    /// Low enough to see the page, and while something is typed only a box or two over the keyboard. With a list to choose
    /// from it has room for a few of it.
    private var height: CGFloat { min(room * (tool.opensUp ? 0.86 : 0.94), isUp ? .infinity : isTyping ? (workspace.isChoosing ? 330 : 210) : (workspace.isChoosing ? 430 : 350) + foot) }
    private static let grip: CGFloat = 20
    /// A tool with a larger size of its own knows whether it is at it: something on its panel may ask for that too.
    private var isUp: Bool { tool.opensUp ? tool.isPanelOpen : isTall }
    private func raise(_ isUp: Bool) { if tool.opensUp { tool.isPanelOpen = isUp } else { isTall = isUp } }

    var body: some View {
        VStack(spacing: 0) {
            grip
            tool.panel(workspace).environment(\.siteHomeBar, isTyping ? 0 : foot).environment(\.cmsIsRaised, true)
        }
        .frame(height: max(80, min(room * 0.94, height - pull)))
        .clipShape(shape)
        .overlay(alignment: .topTrailing) { SitePanelClose(action: close).padding(.top, Self.grip) }
        .background { shape.fill(SiteShade.ground).shadow(color: .black.opacity(0.24), radius: 18, y: -3).ignoresSafeArea(edges: .bottom) } // theme-exempt: the shadow of something over the page
        // Where the page is as dark as the panel, a shadow alone is not seen.
        .overlay { shape.strokeBorder(Color.ripul(.separator), lineWidth: 0.5).ignoresSafeArea(edges: .bottom).allowsHitTesting(false) }
        .background { SiteAppSolid().ignoresSafeArea(edges: .bottom) }
        // Large, it covers most of what is being coloured.
        .opacity(isUp && tool.isPanelQuiet ? 0.22 : 1)
        .animation(.easeOut(duration: 0.18), value: tool.isPanelQuiet)
        .animation(.snappy, value: isUp)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { workspace.panelTop = $0 }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
        .ignoresSafeArea(.container, edges: .bottom)
        .background { Color.clear.ignoresSafeArea(.keyboard).onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { foot = $0 } }
        .animation(.snappy, value: isTyping)
        .animation(.snappy, value: workspace.isChoosing)
        .onDisappear { workspace.panelTop = nil }
    }

    private var shape: UnevenRoundedRectangle { UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous) }

    /// Pulled up it shows more, pulled down less, and then nothing.
    private var grip: some View {
        Capsule().fill(Color.ripul(.textQuaternary)).frame(width: 36, height: 5)
            .frame(maxWidth: .infinity, minHeight: Self.grip)
            // Taller for a finger than it looks.
            .contentShape(Rectangle().inset(by: -10))
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .updating($pull) { drag, pull, _ in pull = drag.translation.height }
                    .onEnded { drag in
                        let way = drag.predictedEndTranslation.height
                        withAnimation(.snappy) {
                            if way < -50 { raise(true) } else if way > 50 { if isUp { raise(false) } else { close() } }
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(isUp ? "Show less of the settings" : "Show more of the settings")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { raise(!isUp) }
            .accessibilityIdentifier("Sites.grip")
    }
}

/// The keyboard comes up over the foot of settings that stand beside the page. They stay the size they are,
/// and are told how much of them it covers, as they are of iOS's own bars.
struct SiteOverKeyboard: ViewModifier {
    @ObservedObject var workspace: SiteWorkspace
    @State private var foot: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.bottom, workspace.panelTop.map { max(0, foot - $0) } ?? 0)
            // iOS first asks how tall all of it would be in what the keyboard leaves. With what it covers counted
            // again here, that was more than a phone on its side has, and the screen moved to make up for it.
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { foot = $0 }
    }
}

/// Puts the settings away.
struct SitePanelClose: View {
    let action: () -> Void

    var body: some View {
        Button("Close", systemImage: "xmark", action: action)
            .labelStyle(.iconOnly)
            .font(.ripul(.footnote, weight: .bold))
            .foregroundStyle(.ripul(.textSecondary))
            .frame(width: 30, height: 30)
            .background(Color.ripul(system: .tertiarySystemFill), in: .circle)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .buttonStyle(SitePressed())
            .padding(.trailing, 6)
            .accessibilityIdentifier("SiteAppBar.closeSettings")
    }
}

extension UIView {
    /// This box and what stands just under it, in sight in the list it is in.
    func showWhileTyping() {
        var view = superview
        while let here = view, !(here is UIScrollView) { view = here.superview }
        guard let list = view as? UIScrollView else { return }
        list.scrollRectToVisible(convert(bounds, to: list).insetBy(dx: 0, dy: -36), animated: true)
    }
}
#endif
