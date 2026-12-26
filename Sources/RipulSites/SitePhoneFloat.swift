#if os(iOS) && !targetEnvironment(macCatalyst)
import RipulAgentCore
import RipulCmsUI
import SwiftUI

/// A site's phone in a small window over the whole app, as a simulator is floated out of Simulators: the phone itself, to look
/// at and to use wherever somebody goes. There is one at a time.
@MainActor
public final class SitePhoneFloat: ObservableObject {
    public static let shared = SitePhoneFloat()

    struct Floated: Identifiable {
        let site: SiteSummary
        let workspace: SiteWorkspace
        let phone: SitePhone
        /// Kept here, whatever shows it.
        let screen: UIViewController
        var id: SitePhone.ID { phone.id }
    }

    @Published private(set) var floated: Floated?
    /// Put down to a round button.
    @Published var isDown = false
    /// Somebody goes back to the site it is of. Whichever screen has the sites takes them there.
    @Published var returns: Floated?
    /// The app has a place for one (`ripulFloatingSitePhone`). Without it nobody is offered it.
    @Published fileprivate(set) var hasPlace = false

    func float(_ phone: SitePhone, of workspace: SiteWorkspace) {
        guard let site = workspace.site else { return }
        end()
        floated = Floated(site: site, workspace: workspace, phone: phone, screen: SitePhoneFrame.screen(of: phone, in: workspace))
        phone.isFloating = true
        workspace.isFilled = false
        isDown = false
    }

    /// The phone is on its desk again, if that is still there, with the app on it as it was.
    func end() {
        guard let floated else { return }
        self.floated = nil
        floated.phone.isFloating = false
        // Nobody else has its screen until the desk has taken it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { withExtendedLifetime(floated) {} }
        // With the site closed, it was all that kept it.
        if !floated.workspace.hasDesk { Task { await floated.workspace.editor.save() } }
    }

    /// The site comes first and its phone after it: with nowhere to go to for a moment, it was out of the window, and an app
    /// that has been out of it starts again.
    func goBack() {
        guard let floated else { return }
        floated.workspace.activeID = floated.phone.id
        returns = floated
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.floated?.id == floated.id else { return }
            withAnimation(.snappy) { self.end() }
        }
    }
}

public extension View {
    /// Holds a site's phone that was floated out of Sites, over this view: the app's whole window. `open` goes to the
    /// screen that has the sites. While nobody is `allowed` in Sites there is none.
    func ripulFloatingSitePhone(allowed: Bool, open: @escaping () -> Void) -> some View { modifier(SitePhoneFloatPlace(allowed: allowed, open: open)) }
}

private struct SitePhoneFloatPlace: ViewModifier {
    let allowed: Bool
    let open: () -> Void

    func body(content: Content) -> some View {
        content
            .overlay { SitePhoneFloatLayer(allowed: allowed, open: open) }
            .background { SitePhoneGround().accessibilityHidden(true) }
    }
}

/// What lies over the app's window: the floated phone, or nothing.
struct SitePhoneFloatLayer: View {
    let allowed: Bool
    let open: () -> Void
    @ObservedObject private var float = SitePhoneFloat.shared

    var body: some View {
        ZStack {
            Color.clear.allowsHitTesting(false)
            if let floated = float.floated {
                SitePhoneFloatWindow(phone: floated.phone, workspace: floated.workspace, float: float, open: open).id(floated.id).ignoresSafeArea().transition(.opacity)
            }
        }
        .onAppear { float.hasPlace = true }
        .onChange(of: allowed) { _, allowed in if !allowed { float.end() } }
    }
}

/// The window: a bar to move it by, over the phone.
private struct SitePhoneFloatWindow: View {
    @ObservedObject var phone: SitePhone
    @ObservedObject var workspace: SiteWorkspace
    @ObservedObject var float: SitePhoneFloat
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// A finger that moves the window may have begun on one of its buttons, and lifts as a press of it.
    @State private var isHeld = false
    /// The whole of the app's window.
    @State private var room = CGSize.zero

    private static let bar: CGFloat = 45, gap: CGFloat = 7, button: CGFloat = 42, edge: CGFloat = 3
    private var name: String { workspace.page(phone.pageId)?.title ?? "Page" }

    var body: some View {
        ZStack {
            Color.clear.allowsHitTesting(false).onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
            if room != .zero { window }
        }
        // An agent asked in the chat under it changes the site, and nothing tells an app that: while it is looked at, when the
        // site was last changed is asked for every few seconds, and the site itself only once it was.
        .task(id: scenePhase == .active && !float.isDown) { if scenePhase == .active, !float.isDown { await workspace.editor.follow() } }
        // Its site's own page opens what signs somebody in. With that away, they are taken there first.
        .onReceive(workspace.showing.wanted) { asked in
            guard !workspace.hasDesk else { return }
            goBack()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { workspace.showing.wanted.send(asked) }
        }
    }

    private var window: some View {
        let size = phone.setup.size, shape = size.width / size.height, head = Self.bar + Self.gap
        // One on its side, or an open Duo, starts wider: as wide as an upright one there would be little of it to see.
        let isWide = shape > 0.8
        let opening = isWide ? min(room.width * 0.72, 460) : min(max(room.width * 0.44, 172), 300)
        return RipulFloatingPanel(storageKey: isWide ? "ripul.floatedSite.wide" : "ripul.floatedSite", defaultSize: CGSize(width: opening, height: opening / shape + head),
                           minSize: CGSize(width: 150, height: 150 / shape + head), showsResizeGrip: !float.isDown, aspectRatio: shape, toolbarHeight: head,
                           contentInsets: UIEdgeInsets(top: 52, left: 4, bottom: 88, right: 4), movesFromTopStrip: float.isDown ? nil : head, keepsTrailingEdge: true) { panel in
            let width = min(panel.width, room.width, max(120, (room.height - head) * shape))
            FloatingPanelCollapse(collapsed: float.isDown, expanded: CGSize(width: width, height: width / shape + head), animation: reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.88), keepsPanel: true) {
                VStack(spacing: Self.gap) {
                    bar(width: width)
                    SitePhoneFrame(phone: phone, workspace: workspace, scale: width / size.width, floats: true)
                        .frame(width: width, height: width / shape)
                        .background {
                            RoundedRectangle(cornerRadius: phone.setup.phone.corner * width / size.width + Self.edge, style: .continuous)
                                .fill(Color(white: 0.07)) // theme-exempt: the colour of a phone's edge
                                .padding(-Self.edge)
                                .shadow(color: .black.opacity(0.28), radius: 16, y: 6) // theme-exempt: the shadow a phone casts
                        }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("Sites.float")
            } minimised: {
                Button { if !isHeld { float.isDown = false } } label: {
                    Image(systemName: "iphone").font(.ripul(.title3, weight: .semibold)).foregroundStyle(.ripul(.text)).frame(width: 56, height: 56).contentShape(Circle()).ripulGlassCapsule()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show \(name)")
                .accessibilityIdentifier("Sites.float.up")
            }
        }
        .onGesture { isHeld = $0 }
        // Each shape has a size of its own that it was left at.
        .id(isWide)
    }

    private func goBack() { float.goBack(); open() }

    private func bar(width: CGFloat) -> some View {
        let each = min(Self.button, (width - 12) / 4)
        return HStack(spacing: 0) {
            tool("xmark", "Close", "close", each) { withAnimation(.snappy) { float.end() } }
            RipulMenu { MenuIcons { choices } } label: { icon("ellipsis", each) }
                .buttonStyle(.plain)
                .accessibilityLabel("Phone and Page")
                .accessibilityIdentifier("Sites.float.menu")
            Text(verbatim: width - 12 - 4 * each >= 60 ? name : "").font(.ripul(.subheadline, weight: .semibold)).foregroundStyle(.ripul(.text)).lineLimit(1).frame(maxWidth: .infinity)
            tool("pip.exit", "Back to Sites", "back", each) { goBack() }
            tool("minus", "Put Down", "down", each) { float.isDown = true }
        }
        .padding(.horizontal, 6)
        .frame(width: width, height: Self.bar)
        .contentShape(Rectangle())
        .ripulGlassCapsule(interactive: false)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var choices: some View {
        RipulMenu {
            MenuIcons { ForEach(workspace.pages) { page in Button(page.title, systemImage: page.id == phone.pageId ? "checkmark" : page.symbol ?? "doc") { phone.controller.open(pageSlug: page.slug) } } }
        } label: { Label("Page: \(name)", systemImage: "doc") }
        RipulMenu { MenuIcons { SitePhoneSizeMenu(phone: phone, workspace: workspace) } } label: { Label(phone.setup.name, systemImage: phone.setup.phone.symbol) }
        Section { // theme-exempt: a menu's groups, not a list's
            Button("Back to Sites", systemImage: "pip.exit", action: goBack)
            Button("Close", systemImage: "xmark") { withAnimation(.snappy) { float.end() } }
        }
    }

    private func tool(_ symbol: String, _ label: LocalizedStringKey, _ id: String, _ width: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button { if !isHeld { action() } } label: { icon(symbol, width) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityIdentifier("Sites.float.\(id)")
    }

    private func icon(_ symbol: String, _ width: CGFloat) -> some View {
        Image(systemName: symbol).font(.ripul(.body, weight: .semibold)).foregroundStyle(.ripul(.text)).frame(width: width, height: Self.bar).contentShape(Rectangle())
    }
}

/// In a phone's place on its desk while it is over the app.
struct SitePhoneAway: View {
    let phone: SitePhone
    let corner: CGFloat

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "pip.enter").font(.ripul(.largeTitle)).foregroundStyle(.ripul(.textSecondary))
            Text("Over the App").font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.textSecondary))
            Button { withAnimation(.snappy) { SitePhoneFloat.shared.end() } } label: {
                Text("Bring It Back").font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.text)).padding(.horizontal, 16).frame(height: 44).contentShape(Capsule()).ripulGlassCapsule()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("Sites.phone.bringBack")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Color.ripul(.surface)) }
    }
}
#elseif os(iOS)
import SwiftUI

public extension View {
    /// On a Mac a phone is a window on its site's desk, and stays there.
    func ripulFloatingSitePhone(allowed: Bool, open: @escaping () -> Void) -> some View { self }
}

struct SitePhoneFloatLayer: View {
    let allowed: Bool
    let open: () -> Void
    var body: some View { EmptyView() }
}
#endif
