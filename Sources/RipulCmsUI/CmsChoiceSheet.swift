import SwiftUI

/// Where a field's list of choices opens as a sheet of glass.
enum CmsChoiceSheetPlace {
    static let margin: CGFloat = 8

    /// From iOS 26, whose own menus grow out of what opens them. A Mac's window has a pop-over, unless the page is on a phone in Sites.
    @MainActor
    static func isUsed(on runtime: CmsRuntime) -> Bool {
        #if os(iOS)
        guard #available(iOS 26, *) else { return false }
        #if targetEnvironment(macCatalyst)
        return runtime.phoneLayer != nil
        #else
        return true
        #endif
        #else
        return false
        #endif
    }

    /// Over the field, as the system's own pop-up menus are: its leading edge on the field's, its middle on the field's middle, and
    /// moved by as much as keeps all of it `margin` inside the space between the clock and the home indicator. No taller than that, and
    /// where it is as wide as it can be, something of the page shows on both sides of it.
    static func frame(field: CGRect, width: CGFloat, height: CGFloat, screen: CGSize, top: CGFloat, bottom: CGFloat) -> CGRect {
        let width = min(width, max(0, screen.width - 4 * margin))
        let low = top + margin, high = max(low, screen.height - bottom - margin)
        let height = min(height, high - low)
        return CGRect(x: min(max(margin, field.minX), max(margin, screen.width - margin - width)),
                      y: min(max(low, field.midY - height / 2), high - height), width: width, height: height)
    }
}

#if os(iOS)
/// A field's choices as a sheet of Liquid Glass that grows out of the field and goes back into it, as the system's own menus do from
/// iOS 26. It is drawn over the whole screen in a clear cover, with the page a little dimmed, and scrolls where they don't all fit.
/// Before iOS 26 the same rows are in a pop-over (`CmsDropdownChoice`).
@available(iOS 26, *)
struct CmsChoiceSheet<Rows: View>: View {
    /// The field, in the window's points.
    let field: CGRect
    let width: CGFloat
    /// Takes the cover away, once the sheet has gone back into the field.
    let close: () -> Void
    /// The rows. What they are given goes back into the field: one that was chosen has been by then.
    @ViewBuilder let rows: (_ leave: @escaping () -> Void) -> Rows
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.ripulPhone) private var phone
    @State private var isOpen = false
    @State private var isLeaving = false
    /// All of the rows, as tall as they are. Nothing is shown until it is known.
    @State private var height: CGFloat = 0

    private static var corner: CGFloat { 32 }

    var body: some View {
        // scroll-ok: the whole screen's size, read once by the cover, and not in anything that scrolls
        GeometryReader { space in
            let room = insets
            let open = CmsChoiceSheetPlace.frame(field: field, width: width, height: height, screen: space.size, top: room.top, bottom: room.bottom)
            let now = isOpen ? open : field
            let shape = RoundedRectangle(cornerRadius: isOpen ? Self.corner : field.height / 2, style: .continuous)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(isOpen ? 0.18 : 0) // theme-exempt: a scrim, black in light and dark alike
                    .contentShape(Rectangle())
                    .onTapGesture(perform: leave)
                    .accessibilityHidden(true)
                ScrollView {
                    rows(leave)
                        .frame(width: open.width)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { rise(to: $0) }
                }
                .scrollBounceBehavior(.basedOnSize)
                // The rows are the size they will be while the glass grows round them.
                .frame(width: open.width, height: open.height)
                .scaleEffect(x: isOpen ? 1 : field.width / max(open.width, 1), y: isOpen ? 1 : field.height / max(open.height, 1))
                .opacity(isOpen ? 1 : 0)
                .animation(isOpen ? .easeOut(duration: 0.3).delay(0.05) : .smooth(duration: 0.18), value: isOpen)
                .frame(width: now.width, height: now.height)
                .clipShape(shape)
                // scroll-ok: one sheet over the whole page, there only while its list is open, and its rows scroll inside it
                .glassEffect(.regular, in: shape)
                // Back in the field, it gives way to it.
                .opacity(isOpen || !isLeaving ? 1 : 0)
                .position(x: now.midX, y: now.midY)
                .allowsHitTesting(isOpen)
            }
        }
        .ignoresSafeArea()
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, leave)
        // An address or a notification can open a page while it is up, and it isn't that page's.
        .onReceive(runtime.$pendingNavigation.dropFirst()) { if $0 != nil { leave() } }
    }

    private func rise(to rows: CGFloat) {
        guard rows > 0, !isLeaving else { return }
        guard isOpen else {
            height = rows
            withAnimation(.spring(duration: 0.5, bounce: 0.24)) { isOpen = true }
            return
        }
        withAnimation(.smooth(duration: 0.25)) { height = rows }
    }

    private func leave() {
        guard !isLeaving else { return }
        withAnimation(.smooth(duration: 0.28)) { (isOpen, isLeaving) = (false, true) }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            close()
        }
    }

    private var insets: (top: CGFloat, bottom: CGFloat) {
        if let phone { return (phone.insets.top, phone.insets.bottom) }
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return (window?.safeAreaInsets.top ?? 0, window?.safeAreaInsets.bottom ?? 0)
    }
}
#endif

/// Opens a field's list of choices: as the sheet of glass from iOS 26, and before it, or in a Mac's window, in a pop-over.
struct CmsChoiceListOpener<Sheet: View, Popover: View>: ViewModifier {
    @Binding var isOpen: Bool
    let runtime: CmsRuntime
    /// How wide the sheet is, less what doesn't fit the screen.
    let width: CGFloat
    /// The rows alone: the sheet scrolls them and is as tall as they are.
    @ViewBuilder let sheet: (_ leave: @escaping () -> Void) -> Sheet
    @ViewBuilder let popover: () -> Popover
    #if os(iOS)
    @State private var place = CmsWindowFrameReader()
    /// The field the sheet grows out of, while the sheet is up.
    @State private var field: CGRect?
    @State private var onPhone = UUID()
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26, *), CmsChoiceSheetPlace.isUsed(on: runtime) {
            content
                .background(CmsWindowFrameProbe(reader: place))
                .onChange(of: isOpen) { _, open in
                    guard open else { return close() }
                    guard let frame = place.frame else { isOpen = false; return }
                    still { field = frame }
                    runtime.phoneLayer?.show(.init(id: onPhone, slides: false, view: AnyView(glass(from: frame)), close: close))
                }
                .fullScreenCover(isPresented: runtime.phoneLayer == nil ? shown : .constant(false)) {
                    if let field { glass(from: field).cmsSeeThroughCover() }
                }
        } else {
            content.cmsPopover(isPresented: $isOpen, arrowEdge: .top, content: popover)
        }
        #else
        content.cmsPopover(isPresented: $isOpen, arrowEdge: .top, content: popover)
        #endif
    }

    #if os(iOS)
    @available(iOS 26, *)
    private func glass(from field: CGRect) -> some View {
        CmsChoiceSheet(field: field, width: width, close: close, rows: sheet).environmentObject(runtime)
    }

    private var shown: Binding<Bool> { Binding(get: { field != nil }, set: { if !$0 { close() } }) }

    private func close() {
        guard field != nil else { return }
        still { field = nil }
        runtime.phoneLayer?.take(onPhone)
        isOpen = false
    }

    /// The cover comes and goes without the system's slide: all that is seen of it is the sheet growing and going back.
    private func still(_ change: () -> Void) {
        var at = Transaction()
        at.disablesAnimations = true
        withTransaction(at, change)
    }
    #endif
}
