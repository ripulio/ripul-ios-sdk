#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import UIKit
import RipulAgent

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
    @GestureState private var pull: CGFloat = 0

    /// Low enough to see the page, and while something is typed only a box or two over the keyboard.
    private var height: CGFloat { min(room * 0.94, isTall ? .infinity : isTyping ? 196 : 340) }

    var body: some View {
        VStack(spacing: 0) {
            grip
            tool.panel(workspace)
        }
        .frame(height: max(80, min(room * 0.94, height - pull)))
        .clipShape(shape)
        .overlay(alignment: .topTrailing) { SitePanelClose(action: close) }
        .background { shape.fill(Color.ripul(.canvas)).shadow(color: .black.opacity(0.2), radius: 16, y: -2).ignoresSafeArea(edges: .bottom) } // theme-exempt: the shadow of something over the page
        .background { SiteAppSolid().ignoresSafeArea(edges: .bottom) }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { workspace.panelTop = $0 }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
        .animation(.snappy, value: isTyping)
        .onDisappear { workspace.panelTop = nil }
    }

    private var shape: UnevenRoundedRectangle { UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous) }

    /// Pulled up it shows more, pulled down less, and then nothing.
    private var grip: some View {
        Capsule().fill(Color.ripul(.textQuaternary)).frame(width: 36, height: 5)
            .frame(maxWidth: .infinity, minHeight: 24)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .updating($pull) { drag, pull, _ in pull = drag.translation.height }
                    .onEnded { drag in
                        let way = drag.predictedEndTranslation.height
                        withAnimation(.snappy) {
                            if way < -50 { isTall = true } else if way > 50 { if isTall { isTall = false } else { close() } }
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(isTall ? "Show less of the settings" : "Show more of the settings")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { isTall.toggle() }
            .accessibilityIdentifier("Sites.grip")
    }
}

/// Puts the settings away.
struct SitePanelClose: View {
    let action: () -> Void

    var body: some View {
        Button("Close", systemImage: "xmark", action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.ripul(SiteText.label, weight: .semibold))
            .foregroundStyle(.ripul(.textSecondary))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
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
