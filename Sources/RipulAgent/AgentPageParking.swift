#if os(iOS)
import SwiftUI
import UIKit
import WebKit

/// The bridge's page, owned by the app rather than by the view showing it
/// (`NativeChatPerformance.parkedAgentPage`, off by default), as macOS's `AgentPage` is.
///
/// `AgentWebView` builds its page when SwiftUI makes the view and retires it when SwiftUI takes the
/// view away; between those, the view leaves the window whenever the Agents tab isn't selected, and
/// WebKit slows or suspends a page that is out of the window. An owned page is built once, with
/// `inactiveSchedulingPolicy = .none`, and while no slot in a window shows it, it waits in the
/// window's parking view: inside the window's bounds at (0, 0), 1×1 and clipped, behind the
/// window's content, never hidden, at the last real size it had, with the page told it is out of
/// sight. A slot that comes back into a window takes it again without a reload.
/// `docs/plans/agents-split-container.md`, "The web view".
@MainActor
final class AgentPageIOS {
    /// One page per bridge. A configuration with another address retires the old page.
    private static var pages: [ObjectIdentifier: AgentPageIOS] = [:]

    static func page(for configuration: AgentConfiguration, bridge: AgentBridge) -> AgentPageIOS {
        let id = ObjectIdentifier(bridge)
        if let page = pages[id], !page.isRetired, page.address == configuration.embeddedURL { return page }
        pages[id]?.retire()
        let page = AgentPageIOS(configuration: configuration, bridge: bridge)
        pages[id] = page
        return page
    }

    let controller: KeyboardAttachedWebViewController
    let address: URL
    private let coordinator: AgentWebView.Coordinator
    private weak var bridge: AgentBridge?
    private(set) var isRetired = false
    /// The slot showing the page; the newest one made wins.
    weak var slot: AgentPageSlotController?
    /// Below this a slot is a placeholder, not a place to read a page (as macOS's container).
    static let smallestRealSize: CGFloat = 50
    private var lastRealSize = CGSize(width: 390, height: 844)
    private var outOfSightBeforeParking: Bool?

    private init(configuration: AgentConfiguration, bridge: AgentBridge) {
        self.bridge = bridge
        address = configuration.embeddedURL
        coordinator = AgentWebView.Coordinator(
            bridge: bridge, baseHost: configuration.baseURL.host, standalone: configuration.standalone)
        AgentPageLifecycle.expectNextPage(reason: "owned page (parkedAgentPage)")
        controller = AgentWebViewRepresentable.makeController(
            configuration: configuration, bridge: bridge, coordinator: coordinator,
            navigationInset: nil, restingDrop: 0, keepsRunningOutsideWindow: true)
        controller.loadViewIfNeeded()
        PerfJournal.append("[AGENTPAGE] made")
    }

    func noteSize(_ size: CGSize) {
        if size.width >= Self.smallestRealSize, size.height >= Self.smallestRealSize { lastRealSize = size }
    }

    /// Into the window's parking view, or nowhere if there is no window yet.
    func park(in window: UIWindow?) {
        guard !isRetired else { return }
        let view = controller.view!
        if let parent = controller.parent {
            controller.willMove(toParent: nil)
            view.removeFromSuperview()
            controller.removeFromParent()
            _ = parent
        }
        guard let window else {
            view.removeFromSuperview()
            PerfJournal.append("[AGENTPAGE] parked out of any window")
            return
        }
        let parking = AgentPageParkingView.parking(in: window)
        if view.superview !== parking {
            view.removeFromSuperview()
            view.translatesAutoresizingMaskIntoConstraints = true
            view.autoresizingMask = []
            parking.addSubview(view)
        }
        view.frame = CGRect(origin: .zero, size: lastRealSize)
        if let bridge, outOfSightBeforeParking == nil {
            outOfSightBeforeParking = bridge.pageOutOfSight
            bridge.setPageOutOfSight(true)
        }
        PerfJournal.append("[AGENTPAGE] parked \(Int(lastRealSize.width))x\(Int(lastRealSize.height))")
    }

    /// Into a slot that is in a window.
    func show(in slot: AgentPageSlotController) {
        guard !isRetired else { return }
        self.slot = slot
        let view = controller.view!
        if controller.parent !== slot {
            if controller.parent != nil {
                controller.willMove(toParent: nil)
                controller.removeFromParent()
            }
            view.removeFromSuperview()
            slot.addChild(controller)
            view.translatesAutoresizingMaskIntoConstraints = true
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.frame = slot.view.bounds
            slot.view.addSubview(view)
            controller.didMove(toParent: slot)
            PerfJournal.append("[AGENTPAGE] shown \(Int(slot.view.bounds.width))x\(Int(slot.view.bounds.height))")
        }
        if let bridge, let before = outOfSightBeforeParking {
            outOfSightBeforeParking = nil
            bridge.setPageOutOfSight(before)
        }
    }

    func retire() {
        guard !isRetired else { return }
        isRetired = true
        let webView = controller.content.webView
        controller.view.removeFromSuperview()
        bridge?.detachToolStripAnchor()
        AgentWebView.retire(webView)
        AgentPageLifecycle.retired(webView, bridge: bridge)
        PerfJournal.append("[AGENTPAGE] retired")
    }
}

/// The window's parking view: at index 0 in the window, so behind the root view controller's view,
/// inside the window's bounds, 1×1, clipped, never hidden. WebKit's unobscured rect is the web
/// view's bounds clipped by its ancestors and the window, so the frame stays inside the window;
/// at negative coordinates it collapses to zero. `ripul.agentPage.parkingSize` (debug) grows it
/// to 64×64 at alpha 0.01, the fallback if a compositor treats 1×1 as occluded.
final class AgentPageParkingView: UIView {
    static func parking(in window: UIWindow) -> AgentPageParkingView {
        if let existing = window.subviews.first(where: { $0 is AgentPageParkingView }) as? AgentPageParkingView {
            return existing
        }
        let large = UserDefaults.standard.bool(forKey: "ripul.agentPage.parkingLarge")
        let view = AgentPageParkingView(frame: CGRect(x: 0, y: 0, width: large ? 64 : 1, height: large ? 64 : 1))
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        view.alpha = large ? 0.01 : 1
        view.accessibilityElementsHidden = true
        window.insertSubview(view, at: 0)
        return view
    }
}

/// Shows the owned page while this slot is in a window; parks it when the slot leaves one.
final class AgentPageSlotController: UIViewController {
    let page: AgentPageIOS

    init(page: AgentPageIOS) {
        self.page = page
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let view = SlotView()
        view.backgroundColor = .clear
        view.onWindow = { [weak self] window in self?.windowChanged(window) }
        self.view = view
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        page.noteSize(view.bounds.size)
    }

    private var lastWindow: UIWindow?

    private func windowChanged(_ window: UIWindow?) {
        if let window {
            lastWindow = window
            // Only the newest slot takes the page back; an older one going away leaves it.
            if page.slot == nil || page.slot === self { page.show(in: self) }
        } else if page.slot === self {
            // Not on the spot: a move between controllers (the chat's own layer) takes the slot out
            // of the window and back within the same turn, and parking then reparented the web view
            // twice for each move (simulator, 22 November 2026). Parked only if still out a moment on.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.view.window == nil, self.page.slot === self else { return }
                self.page.park(in: self.lastWindow)
            }
        }
    }

    func letGo() {
        guard page.slot === self else { return }
        page.slot = nil
        page.park(in: lastWindow ?? view.window)
    }

    private final class SlotView: UIView {
        var onWindow: ((UIWindow?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindow?(window)
        }
    }
}

/// The SwiftUI side: shows the bridge's owned page, with the keyboard's insets as `AgentWebView`
/// passes them. Taking this view away parks the page; it never retires it.
struct OwnedAgentPageRepresentable: UIViewControllerRepresentable {
    let configuration: AgentConfiguration
    let bridge: AgentBridge
    let keyboardNavigationInset: CGFloat?
    let keyboardRestingDrop: CGFloat
    var suppressScrollEdgeEffects: Bool = false

    func makeUIViewController(context: Context) -> AgentPageSlotController {
        let page = AgentPageIOS.page(for: configuration, bridge: bridge)
        let slot = AgentPageSlotController(page: page)
        page.slot = slot
        page.controller.update(navigationInset: keyboardNavigationInset,
                               restingDrop: keyboardRestingDrop,
                               suppressScrollEdgeEffects: suppressScrollEdgeEffects)
        return slot
    }

    func updateUIViewController(_ slot: AgentPageSlotController, context: Context) {
        slot.page.controller.update(navigationInset: keyboardNavigationInset,
                                    restingDrop: keyboardRestingDrop,
                                    suppressScrollEdgeEffects: suppressScrollEdgeEffects)
    }

    static func dismantleUIViewController(_ slot: AgentPageSlotController, coordinator: ()) {
        slot.letGo()
    }
}
#endif
