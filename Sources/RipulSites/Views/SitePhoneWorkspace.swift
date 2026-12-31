#if os(iOS) && !targetEnvironment(macCatalyst)
import Combine
import SwiftUI
import RipulCmsCore
import RipulThemeKit
import RipulUI

/// The iPhone's workspace, Ripul's `site_open` page: a phone at a time, or several side by side to compare, with the pages,
/// the outline and the settings a tap away. The phones are live, and are what a page can't draw (`SitePhoneDesk`). The bar
/// over it is the app's (`SitesBar`).
struct SitePhoneWorkspace: View {
    @ObservedObject var workspace: SiteWorkspace
    let notices: SiteNotices
    let panel: (SitePanel) -> AnyView

    @Environment(\.horizontalSizeClass) private var width
    @State private var room: CGFloat = 0
    /// What iOS keeps for itself at the screen's edges, which a phone that fills it lies over.
    @State private var edges = EdgeInsets()

    private var hasSidePanel: Bool { SitePhoneDesk.hasSidePanel(width, room) }

    var body: some View {
        SitesPage(slug: "site_open", rows: [SiteOpenRows.strip: [SiteOpenRows.strip(of: workspace)]],
                  slots: ["sites.phones": { [workspace] part in AnyView(SitePhoneDesk(workspace: workspace, part: part)) }]) { name, said in
            // Beside the page a tool's list is its panel's other side, and is there already while nothing is picked.
            if name == "open.list", hasSidePanel, let tool = workspace.tool {
                if tool.hasPicked(workspace) { withAnimation(.snappy) { workspace.showsOutline.toggle() } }
            } else { SiteOpenRows.act(name, said, on: workspace) }
        }
            .environment(\.siteScreenEdges, edges)
            // Under the buttons over a phone, which stay there to be pressed. They lie over its page, which would take
            // their taps from them.
            .overlay(alignment: .top) {
                notices.background { SiteAppSolid() }.padding(12).padding(.top, SitePhoneCard.head)
                    .padding(.trailing, SitePhoneDesk.panelWidth(of: workspace, hasSidePanel: hasSidePanel, edges))
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .ignoresSafeArea(.container, edges: workspace.isFilled ? .all : [])
            .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { edges = $0 }
            .background(Color.ripul(.surfaceSunken).ignoresSafeArea())
            .modifier(SitePhoneSheets(workspace: workspace, sheet: $workspace.sheet, lists: $workspace.lists, hasSidePanel: hasSidePanel, panel: panel))
            // Nearly everything here lies over a page: the settings, their grip and their way out, a notice, the way back from
            // the whole screen.
            .environment(\.touchShortcut, false)
            .onDisappear { workspace.isFilled = false }
    }
}

private struct SiteScreenEdges: EnvironmentKey { static let defaultValue = EdgeInsets() }

extension EnvironmentValues {
    /// What iOS keeps for itself round an open site.
    var siteScreenEdges: EdgeInsets { get { self[SiteScreenEdges.self] } set { self[SiteScreenEdges.self] = newValue } }
}

/// The open site's phones, live, and beside them the settings on an iPhone wide enough: the page's one part of its own.
struct SitePhoneDesk: View {
    @ObservedObject var workspace: SiteWorkspace
    /// What the page has in its slot for them: the buttons over each phone.
    let part: [String: CmsJSON]

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.siteScreenEdges) private var edges
    @State private var room = CGSize.zero
    /// The phone the row has come to. It is in hand once the row is still: taking up each one passed drew everything again
    /// in the middle of the scroll.
    @State private var passed: SitePhone.ID?
    /// Those that are drawn. The rest are built one after another once there is a moment for it, never as they come into sight.
    @State private var built: Set<SitePhone.ID> = []
    /// Whether the row is moving, for who waits for it to stop. Nothing is drawn again for it.
    @State private var moves = CurrentValueSubject<Bool, Never>(false)

    static func hasSidePanel(_ width: UserInterfaceSizeClass?, _ room: CGFloat) -> Bool { width == .regular && room > 700 }
    /// The settings beside the desk, and clear of a Duo's clock where a phone fills the screen.
    static func panelWidth(of workspace: SiteWorkspace, hasSidePanel: Bool, _ edges: EdgeInsets) -> CGFloat {
        hasSidePanel && workspace.tool != nil ? 331 + (workspace.isFilled ? edges.trailing : 0) : 0
    }

    private var hasSidePanel: Bool { Self.hasSidePanel(width, room.width) }
    private var panelWidth: CGFloat { Self.panelWidth(of: workspace, hasSidePanel: hasSidePanel, edges) }
    /// Several phones at once, each smaller.
    private var isWide: Bool { workspace.isWide && !isFilled }
    /// One phone, and nothing else.
    private var isFilled: Bool { workspace.isFilled }

    var body: some View {
        HStack(spacing: 0) {
            desk.overlay { if isFilled { SiteShrinker(room: room) { withAnimation(.snappy) { workspace.isFilled = false } }.transition(.opacity) } }
            if hasSidePanel, let tool = workspace.tool {
                Divider()
                tool.panel(workspace).environment(\.siteTurnsOver, true).modifier(SiteOverKeyboard(workspace: workspace)).padding(.top, 10)
                    // Up against the inset of a screen on its side, its lines would run on under it.
                    .padding(.trailing, 1 + (isFilled ? edges.trailing : 0))
                    .padding(.top, isFilled ? edges.top : 0)
                    .background(SiteShade.ground).frame(width: panelWidth - 1)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
    }

    // MARK: - The phones

    /// All that stand side by side, and one at a time the ones a swipe away.
    private var toBuild: [SitePhone.ID] {
        let ids = workspace.phones.map(\.id)
        guard !isWide, let at = ids.firstIndex(of: workspace.active?.id ?? ids.first ?? UUID()) else { return ids }
        return Array(ids[max(0, at - 1)...min(ids.count - 1, at + 1)])
    }

    private func build() async {
        built.formIntersection(workspace.phones.map(\.id))
        for id in toBuild where !built.contains(id) {
            if id != workspace.active?.id { try? await Task.sleep(for: .milliseconds(140)) }
            // The whole screen stands still while one is made, so never under a finger.
            for await isMoving in moves.values where !isMoving { break }
            guard !Task.isCancelled else { return }
            built.insert(id)
        }
    }

    /// All of the screen. One too large for it, whose edge is then on the screen, keeps a little clear of the screen's.
    private func filled(_ whole: CGSize, by phone: SitePhone) -> CGSize {
        phone.setup.scale(fitting: whole) < 1 ? CGSize(width: whole.width - 16, height: whole.height - 16) : whole
    }

    /// Between two that stand side by side, and at the ends of the row.
    private static let apart: CGFloat = 14, end: CGFloat = 18

    private var desk: some View {
        let desk = max(1, room.height), height = max(1, desk - SitePhoneCard.head - 12)
        let width = max(1, room.width - panelWidth)
        // Side by side, two of them fill the screen, all to one scale: an SE is as small beside a Pro Max as it is.
        let column = min(200, max(160, (width - 2 * Self.end - Self.apart) / 2))
        let sizes = workspace.phones.map(\.setup.size)
        let tallest = sizes.map(\.height).max() ?? 1, widest = sizes.filter { $0.width < $0.height }.map(\.width).max() ?? tallest
        let scale = min(height / tallest, max(column, width / 2.4) / widest, 1)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: isWide ? Self.apart : 0) {
                HStack(alignment: .top, spacing: isWide ? Self.apart : 0) {
                    ForEach(workspace.phones) { phone in
                        SitePhoneCard(phone: phone, workspace: workspace, part: part, isBuilt: phone.id == workspace.active?.id || built.contains(phone.id), room: isWide ? nil : isFilled ? filled(CGSize(width: width, height: room.height), by: phone) : CGSize(width: max(1, width - 40), height: height), scale: scale, column: column)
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
        .scrollPosition(id: $passed)
        .modifier(TellsMoves(moves: moves))
        .onAppear { passed = workspace.activeID }
        .onChange(of: workspace.activeID) { _, id in if passed != id { withAnimation(.snappy) { passed = id } } }
        .task(id: passed) {
            guard let id = passed, workspace.activeID != id, (try? await Task.sleep(for: .milliseconds(180))) != nil else { return }
            workspace.activeID = id
        }
        .task(id: toBuild) { await build() }
        // No taller than it is let be, whatever is in it. The phones are made to fit the page, and without this the page
        // was made to fit the phones too: it never came down again when the screen did, and filling it, it grew for ever.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        // A Duo's clock and tabs stand at its side, and what is scrolled runs on under them: one at a time, the next phone
        // began there.
        .clipShape(Rectangle().inset(by: isWide || isFilled ? -500 : 0))
        .background(Color.ripul(.surfaceSunken))
    }
}

/// Says when the row begins to move and when it is still again. iOS 17 can't.
private struct TellsMoves: ViewModifier {
    let moves: CurrentValueSubject<Bool, Never>

    func body(content: Content) -> some View {
        if #available(iOS 18, *) { content.onScrollPhaseChange { _, phase in moves.send(phase != .idle) } } else { content }
    }
}

/// One phone under the buttons for its page and its model: as large as the room allows, or one of several side by side.
private struct SitePhoneCard: View {
    @ObservedObject var phone: SitePhone
    @ObservedObject var workspace: SiteWorkspace
    @ObservedObject private var float = SitePhoneFloat.shared
    let part: [String: CmsJSON]
    let isBuilt: Bool
    /// The room there is for one phone at a time. Nil, they stand side by side, to `scale` and no narrower than `column`.
    let room: CGSize?
    let scale: CGFloat
    let column: CGFloat

    private static let gap: CGFloat = 12
    /// What stands over a phone takes this much.
    static let head = SitePhoneHead.height + gap

    var body: some View {
        let scale = room.map { phone.setup.scale(fitting: $0) } ?? scale
        let size = CGSize(width: phone.setup.size.width * scale, height: phone.setup.size.height * scale)
        VStack(spacing: Self.gap) {
            if !workspace.isFilled {
                SitePhoneHead(part: part, row: SiteOpenRows.head(of: phone, in: workspace, isShort: room == nil, canFloat: float.hasPlace)).equatable()
                    .frame(width: room?.width ?? max(column, size.width))
            }
            Group {
                if phone.isFloating { SitePhoneAway(phone: phone, corner: phone.setup.phone.corner * scale) }
                else if isBuilt { SitePhoneFrame(phone: phone, workspace: workspace, scale: scale) }
                else { RoundedRectangle(cornerRadius: phone.setup.phone.corner * scale, style: .continuous).fill(Color.ripul(.surface)).overlay { ProgressView() } }
            }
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
