#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import RipulAgent

/// The iPhone's workspace: a phone at a time, or several side by side to compare, with the pages,
/// the outline and the settings a tap away. On an iPhone wide enough the settings stand beside it.
/// The bar over it is the app's (`SitesBar`).
struct SitePhoneWorkspace: View {
    @ObservedObject var workspace: SiteWorkspace
    let notices: AnyView
    let panel: (SitePanel) -> AnyView

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.screenIsShown) private var screenIsShown
    @State private var room = CGSize.zero

    private var hasSidePanel: Bool { width == .regular && room.width > 700 }
    /// Several phones at once, each smaller.
    private var isWide: Bool { workspace.isWide && !isFilled }
    /// One phone, and nothing else.
    private var isFilled: Bool { workspace.isFilled }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Under the buttons over a phone, which stay there to be pressed. They lie over its page, which would take
                // their taps from them.
                desk.overlay(alignment: .top) { notices.background { SiteAppSolid() }.padding(12).padding(.top, SitePhoneCard.head) }
                    .overlay { if isFilled { SiteShrinker(room: room) { withAnimation(.snappy) { workspace.isFilled = false } }.transition(.opacity) } }
                if hasSidePanel, let tool = workspace.tool {
                    Divider()
                    tool.panel(workspace).modifier(SiteOverKeyboard(workspace: workspace)).padding(.top, 10)
                        // Up against the inset of a screen on its side, its lines would run on under it.
                        .padding(.trailing, 1)
                        .background(SiteShade.ground).frame(width: 330)
                }
            }
            if !isFilled { SiteStrip(workspace: workspace).background(Color.ripul(.surfaceSunken)) }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .ignoresSafeArea(.container, edges: isFilled ? .all : [])
        .modifier(SitePhoneSheets(workspace: workspace, sheet: $workspace.sheet, lists: $workspace.lists, hasSidePanel: hasSidePanel, panel: panel))
        // A touch on a page at rest is handed straight to it, past what SwiftUI draws over it. Nearly everything here is
        // drawn over one: the settings, their grip and their way out, a notice, the way back from the whole screen.
        .onChange(of: screenIsShown, initial: true) { _, isShown in CoastScrollTouchFastPath.setRestFastPathBlocked("sites", isShown) }
        .onDisappear {
            CoastScrollTouchFastPath.setRestFastPathBlocked("sites", false)
            workspace.isFilled = false
        }
    }

    // MARK: - The phones

    /// Between two that stand side by side, and at the ends of the row.
    private static let apart: CGFloat = 14, end: CGFloat = 18

    private var desk: some View {
        let desk = max(1, room.height - (isFilled ? 0 : SiteStrip.height)), height = max(1, desk - SitePhoneCard.head - 12)
        let width = max(1, room.width - (hasSidePanel && workspace.tool != nil ? 331 : 0))
        // Side by side, two of them fill the screen, all to one scale: an SE is as small beside a Pro Max as it is.
        let column = min(200, max(160, (width - 2 * Self.end - Self.apart) / 2))
        let sizes = workspace.phones.map(\.setup.size)
        let tallest = sizes.map(\.height).max() ?? 1, widest = sizes.filter { $0.width < $0.height }.map(\.width).max() ?? tallest
        let scale = min(height / tallest, max(column, width / 2.4) / widest, 1)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: isWide ? Self.apart : 0) {
                LazyHStack(alignment: .top, spacing: isWide ? Self.apart : 0) {
                    ForEach(workspace.phones) { phone in
                        SitePhoneCard(phone: phone, workspace: workspace, room: isWide ? nil : isFilled ? room : CGSize(width: max(1, width - 40), height: height), scale: scale, column: column)
                            // One at a time, each fills the desk, so a swipe brings the next.
                            .frame(width: isWide ? nil : width)
                            .frame(height: isFilled ? desk : SitePhoneCard.head + (isWide ? tallest * scale : height), alignment: isWide ? .top : .center)
                            .id(phone.id)
                    }
                }
                .scrollTargetLayout()
                if isWide { SitePhoneAdder(workspace: workspace, height: tallest * scale).padding(.top, SitePhoneCard.head) }
            }
            .padding(.horizontal, isWide ? Self.end : 0)
            // In the middle of the room there is.
            .padding(.top, isWide ? max(8, (height - tallest * scale) / 2) : 0)
            .frame(height: desk, alignment: isWide ? .top : .center)
        }
        // What is swiped then is the app.
        .scrollDisabled(isFilled)
        .scrollTargetBehavior(.viewAligned(limitBehavior: isWide ? .never : .always))
        .scrollPosition(id: $workspace.activeID)
        // No taller than it is let be, whatever is in it. The phones are made to fit the page, and without this the page
        // was made to fit the phones too: it never came down again when the screen did, and filling it, it grew for ever.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(Color.ripul(.surfaceSunken))
    }
}

/// One phone under the buttons for its page and its model: as large as the room allows, or one of several side by side.
private struct SitePhoneCard: View {
    @ObservedObject var phone: SitePhone
    @ObservedObject var workspace: SiteWorkspace
    /// The room there is for one phone at a time. Nil, they stand side by side, to `scale` and no narrower than `column`.
    let room: CGSize?
    let scale: CGFloat
    let column: CGFloat

    private static let gap: CGFloat = 12
    /// What stands over a phone takes this much.
    static let head = SitePhoneButtons.height + gap

    var body: some View {
        let scale = room.map { phone.setup.scale(fitting: $0) } ?? scale
        let size = CGSize(width: phone.setup.size.width * scale, height: phone.setup.size.height * scale)
        VStack(spacing: Self.gap) {
            if !workspace.isFilled { SitePhoneButtons(phone: phone, workspace: workspace, isShort: room == nil).frame(width: room?.width ?? max(column, size.width)) }
            SitePhoneFrame(phone: phone, workspace: workspace, scale: scale)
                .frame(width: size.width, height: size.height)
                .background {
                    RoundedRectangle(cornerRadius: phone.setup.phone.corner * scale + 4, style: .continuous)
                        .fill(Color(white: 0.07)) // theme-exempt: the colour of a phone's edge
                        .padding(-4)
                        .shadow(color: .black.opacity(0.22), radius: 14, y: 6) // theme-exempt: the shadow a phone casts
                }
                .overlay(alignment: .topTrailing) { if room == nil, workspace.phones.count > 1 { SitePhoneRemover(phone: phone, workspace: workspace).offset(x: 15, y: -15) } }
        }
    }
}
#endif
