import SwiftUI

/// Claim a recognised hold before the day's normal tap. Movement cancels
/// the hold and leaves the calendar's horizontal paging gesture in charge.
struct CmsCalendarHoldToAdd: ViewModifier {
    let enabled: Bool
    let add: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .highPriorityGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in add() })
                .accessibilityAction(named: "Add") { add() }
        } else {
            content
        }
    }
}

#if os(iOS)
/// The app can draw the panel above its tab bar without presenting another
/// controller. A calendar embedded outside the app keeps its own cover.
struct CmsCalendarPanelRequest {
    let owner: UUID
    let view: AnyView
    var respectsSafeArea = false
}

private struct CmsCalendarPanelKey: EnvironmentKey {
    static let defaultValue: Binding<CmsCalendarPanelRequest?>? = nil
}

extension EnvironmentValues {
    var cmsCalendarPanel: Binding<CmsCalendarPanelRequest?>? {
        get { self[CmsCalendarPanelKey.self] }
        set { self[CmsCalendarPanelKey.self] = newValue }
    }
}

struct CmsCalendarPanelHost: ViewModifier {
    @State private var panel: CmsCalendarPanelRequest?

    func body(content: Content) -> some View {
        content
            .environment(\.cmsCalendarPanel, $panel)
            .accessibilityHidden(panel != nil)
            .allowsHitTesting(panel == nil)
            .overlay {
                if let panel {
                    if panel.respectsSafeArea {
                        panel.view
                    } else {
                        panel.view.ignoresSafeArea()
                    }
                }
            }
    }
}

/// A day tile panel is centred under the tapped cell, or above it if the
/// lower edge would be clipped. Its host covers the window so a tap outside
/// closes the panel before a control underneath can receive that tap.
struct CmsCalendarDayPanel<PanelContent: View>: View {
    let cell: CGRect
    /// Measured on a phone in Sites, whose corner this covers from.
    var isOnGlass = false
    let options: CmsPopoverOptions
    let dismiss: () -> Void
    @ViewBuilder let content: () -> PanelContent

    var body: some View {
        // scroll-ok: covers the window while a day is open; nothing scrolls it
        GeometryReader { space in
            let origin = isOnGlass ? .zero : space.frame(in: .global).origin
            let source = cell.offsetBy(dx: -origin.x, dy: -origin.y)
            let size = space.size
            let frame = CmsCalendarDayDetails.panelFrame(cell: source, available: size)
            CmsPopoverPanel(source: source, frame: frame, radius: 20, options: options,
                            defaultStyle: .glass, defaultAnimation: .grow, dismiss: dismiss) { _ in
                content()
            }
        }
    }
}
#endif
