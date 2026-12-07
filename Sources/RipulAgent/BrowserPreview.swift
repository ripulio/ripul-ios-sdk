#if os(iOS)
import SwiftUI
import UIKit
import Combine

/// The host supplies a snapshot of its existing browser, without moving or
/// resizing the web view, changing its active tab, or creating another browser.
public struct BrowserPreviewSnapshot {
    public let image: UIImage?
    public let title: String
    public init(image: UIImage?, title: String) { self.image = image; self.title = title }
}

@MainActor
final class BrowserPreviewState: ObservableObject {
    typealias Capture = (Int?) async throws -> BrowserPreviewSnapshot
    var capture: Capture?
    /// Opens the real page in the host's browser. The preview itself is a picture and takes no touches.
    var onOpen: ((Int?) -> Void)?
    @Published private(set) var chatId: String?
    @Published private(set) var title = "Browser"
    @Published private(set) var message: String?
    @Published private(set) var imageSize = CGSize.zero
    @Published var collapsed = false
    @Published private(set) var allowed = true
    /// One of the panel's own gestures (move, grip resize, pinch) has it or
    /// just let go: buttons ignore presses meanwhile.
    var gestureHoldsButtons = false
    let frame = HostScreenPreviewFrame()
    private(set) var tabId: Int?
    private var generation = UUID()
    private var inFlight = false
    private var lastPixels: Data?
    /// The window's dock (`PreviewDockState`): a wide window can hold the browser beside the app.
    weak var dock: PreviewDockState? { didSet { watchDock() } }
    /// The browser itself is in the window's dock, so its picture would only repeat it.
    @Published private(set) var browserDocked = false
    private var dockWatch: AnyCancellable?

    /// Let go in the window's right edge: the dock takes the browser, on this preview's tab.
    func dockIntoWindow() {
        guard let dock else { return }
        collapsed = false
        dock.dock(.browser(tabId: tabId))
    }

    /// Out of the dock: undocked, the picture over the chat again; closed, none,
    /// as the panel's own Close leaves none (the Browser tab still has the page).
    func returnFromDock(tabId: Int?, chatId: String?, open reopened: Bool) {
        guard reopened, let chatId else { close(); return }
        open(chatId: chatId, tabId: tabId)
        collapsed = false
    }

    private func watchDock() {
        dockWatch = dock?.$shown.sink { [weak self] shown in
            // From its panel or carried out of Exposé: the Browser is beside the app.
            let docked = shown?.showsBrowser == true
            if self?.browserDocked != docked { self?.browserDocked = docked }
        }
    }

    var aspectRatio: CGFloat { imageSize.height > 0 ? imageSize.width / imageSize.height : 390.0 / 844 }

    func open(chatId: String, tabId: Int? = nil, automatic: Bool = false) {
        guard capture != nil else { return }
        let sameChat = self.chatId == chatId
        if !sameChat || self.tabId != tabId {
            generation = UUID()
            self.tabId = tabId
            resetFrame()
            title = "Browser"; message = nil
        }
        if !sameChat { self.chatId = chatId }
        // A later tool call follows its tab without undoing the user's minimise.
        if !automatic || !sameChat { collapsed = false }
    }

    /// Go to the real page, and put the picture away: both showing the same tab is one too many.
    func openInBrowser() {
        let tab = tabId
        collapsed = true
        onOpen?(tab)
    }

    func close() {
        generation = UUID()
        chatId = nil; tabId = nil; message = nil
        resetFrame()
    }

    func setAllowed(_ value: Bool) {
        guard allowed != value else { return }
        generation = UUID()
        allowed = value
    }

    func refresh() async {
        guard chatId != nil, allowed, !collapsed, !browserDocked, !inFlight, let capture else { return }
        inFlight = true
        defer { inFlight = false }
        let version = generation
        func current() -> Bool { generation == version && allowed && !collapsed && !browserDocked && !Task.isCancelled }
        do {
            let snapshot = try await capture(tabId)
            guard current() else { return }
            if title != snapshot.title { title = snapshot.title }
            let nextMessage = snapshot.image == nil ? snapshot.title : nil
            if message != nextMessage { message = nextMessage }
            guard let image = snapshot.image else { resetFrame(); return }
            // Keep unchanged frames out of SwiftUI's observation graph.
            let pixels = image.pngData()
            guard pixels == nil || pixels != lastPixels else { return }
            lastPixels = pixels
            if imageSize != image.size { imageSize = image.size }
            frame.image = image
        } catch {
            guard current() else { return }
            let text = "Browser preview unavailable. \(error.localizedDescription)"
            if message != text { message = text }
        }
    }

    private func resetFrame() {
        lastPixels = nil
        if frame.image != nil { frame.image = nil }
        if imageSize != .zero { imageSize = .zero }
    }
}

private struct BrowserPreviewImage: View {
    @ObservedObject var frame: HostScreenPreviewFrame
    var body: some View {
        if let image = frame.image { Image(uiImage: image).resizable().scaledToFit() }
        else { Color.ripul(system: .black) }
    }
}

@available(iOS 26.0, *)
struct BrowserPreviewPanel: View {
    @ObservedObject var state: BrowserPreviewState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.88) }

    var body: some View {
        GeometryReader { geometry in
            if state.chatId != nil && state.allowed && !state.browserDocked {
                let ratio = state.aspectRatio
                RipulFloatingPanel(storageKey: "ripul.browserPreview",
                    defaultSize: CGSize(width: min(geometry.size.width / 3, 300), height: min(geometry.size.width / 3, 300) / ratio),
                    minSize: CGSize(width: 120, height: 120 / ratio), showsResizeGrip: !state.collapsed,
                    aspectRatio: ratio, contentInsets: UIEdgeInsets(top: 52, left: 0, bottom: 88, right: 0), avoidsKeyboard: false,
                    movesToWindowEdges: true, keepsTrailingEdge: true, pinchesToResize: !state.collapsed) { size in
                    let width = min(size.width, geometry.size.width, max(120, geometry.size.height * ratio))
                    let outline = RoundedRectangle(cornerRadius: 16, style: .continuous)
                    // Minimises into the button at its top-right, as the simulator's does.
                    FloatingPanelCollapse(collapsed: state.collapsed, expanded: CGSize(width: width, height: width / ratio), animation: spring) {
                        ZStack(alignment: .topTrailing) {
                            BrowserPreviewImage(frame: state.frame).allowsHitTesting(false)
                            if let message = state.message {
                                Text(message).ripulText().font(.ripul(.caption)).multilineTextAlignment(.center)
                                    .padding(8).padding(.top, 44).frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else if state.imageSize == .zero {
                                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .accessibilityLabel("Loading browser preview")
                            }
                            HStack(spacing: 0) {
                                control("xmark", label: "Close browser preview", id: "close") { state.close() }
                                Spacer(minLength: 0)
                                if state.onOpen != nil {
                                    control("arrow.up.forward.app", label: "Open in Browser", id: "open") { state.openInBrowser() }
                                }
                                control("minus", label: "Minimise browser preview", id: "minimize") { state.collapsed = true }
                            }.padding(4)
                        }
                        .frame(width: width, height: width / ratio)
                        .clipShape(outline).glassEffect(.regular, in: outline)
                        .shadow(color: Color.ripul(system: .black).opacity(0.2), radius: 10, y: 3) // theme-mapping: the panel's shadow unchanged, now on the panel and on its minimised button apart
                        .accessibilityElement(children: .contain).accessibilityLabel(state.title)
                        .accessibilityIdentifier("BrowserPreview.surface")
                    } minimised: {
                        control("globe", label: "Expand browser preview", id: "expand", size: 56) { state.collapsed = false }
                            .contextMenu { MenuIcons { Button("Close preview", role: .destructive) { state.close() } }}
                            .clipShape(Circle()).glassEffect(.regular, in: Circle())
                            .shadow(color: Color.ripul(system: .black).opacity(0.2), radius: 10, y: 3) // theme-mapping: the panel's shadow unchanged, now on the panel and on its minimised button apart
                    }
                }
                .docking(dockOffer)
                .onGesture { [state] in state.gestureHoldsButtons = $0 }
            }
        }.ignoresSafeArea()
    }

    /// Into the window's right edge: the browser itself in the window's dock,
    /// where the host has one to show it in.
    private var dockOffer: FloatingPanelDocking {
        FloatingPanelDocking(
            canDock: { [state] width in state.dock?.canDock(containerWidth: width) ?? false },
            hover: { [state] over in state.dock?.hover(.browser, over) },
            drop: { [state] in state.dockIntoWindow() })
    }

    /// A round button drawn 36 points across over a 44-point touch area.
    private func control(_ symbol: String, label: String, id: String, size: CGFloat = 44, action: @escaping () -> Void) -> some View {
        let drawn = size == 56 ? 56 : min(size, 36)
        return Button { if !state.gestureHoldsButtons { action() } } label: {
            Image(systemName: symbol).font(.ripulIcon(size: size == 56 ? 22 : 13, weight: .semibold)) // theme-mapping: the panel's buttons drawn a touch smaller, as the simulator's (14 Oct 2026)
                .frame(width: drawn, height: drawn)
                .glassEffect(.regular.interactive(), in: Circle())
                .frame(width: size, height: size).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).uiKitIdentifier("BrowserPreview.\(id)")
    }
}

@available(iOS 26.0, *)
final class BrowserPreviewController: UIViewController {
    let state: BrowserPreviewState
    private var updates: Task<Void, Never>?
    private var observations = Set<AnyCancellable>()
    private var appeared = false
    private var requested = false
    init(state: BrowserPreviewState) { self.state = state; super.init(nibName: nil, bundle: nil) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func loadView() { view = HostScreenPreviewPassthroughView() }
    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: BrowserPreviewPanel(state: state).ripulThemeRoot())
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        addChild(host); view.addSubview(host.view)
        host.view.frame = view.bounds; host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.didMove(toParent: self)
        state.$chatId.combineLatest(state.$collapsed, state.$allowed, state.$browserDocked)
            .sink { [weak self] chat, collapsed, allowed, docked in
                self?.requested = chat != nil && !collapsed && allowed && !docked
                self?.syncCapture()
            }.store(in: &observations)
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.willResignActiveNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] notification in
                if notification.name == UIApplication.willResignActiveNotification { self?.stopCapture() }
                else { self?.syncCapture() }
            }.store(in: &observations)
        }
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); appeared = true; syncCapture() }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); appeared = false; stopCapture() }
    private func stopCapture() { updates?.cancel(); updates = nil }
    private func syncCapture() {
        guard appeared, requested, UIApplication.shared.applicationState == .active else { stopCapture(); return }
        guard updates == nil else { return }
        updates = Task { [weak self] in
            while !Task.isCancelled {
                if let self, self.visible, UIApplication.shared.applicationState == .active { await self.state.refresh() }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }
    private var visible: Bool {
        guard view.window != nil else { return false }
        var ancestor: UIView? = view
        while let next = ancestor {
            if next.isHidden || next.alpha < 0.01 { return false }
            ancestor = next.superview
        }
        return true
    }
    deinit { updates?.cancel() }
}

@available(iOS 26.0, *)
private struct BrowserPreviewOverlay: UIViewControllerRepresentable {
    let bridge: AgentBridge
    func makeUIViewController(context: Context) -> BrowserPreviewController { BrowserPreviewController(state: bridge.browserPreview) }
    func updateUIViewController(_ controller: BrowserPreviewController, context: Context) {
        controller.state.setAllowed(!bridge.suppressNativeChatInput)
        if let chat = controller.state.chatId, chat != bridge.currentSourceChatId { controller.state.close() }
    }
}

struct BrowserPreviewPresenter: ViewModifier {
    let bridge: AgentBridge
    private let isShown: () -> Bool
    @Environment(\.ripulPreviewPanelsElsewhere) private var elsewhere

    init(bridge: AgentBridge, shown: Bool = true) {
        self.bridge = bridge
        self.isShown = { shown }
    }

    init(bridge: AgentBridge, shown: @escaping () -> Bool) {
        self.bridge = bridge
        self.isShown = shown
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.overlay { if isShown(), !elsewhere { BrowserPreviewOverlay(bridge: bridge).ignoresSafeArea() } } }
        else { content }
    }
}
#else
import SwiftUI
struct BrowserPreviewPresenter: ViewModifier {
    let bridge: AgentBridge
    init(bridge: AgentBridge, shown: Bool = true) { self.bridge = bridge }
    init(bridge: AgentBridge, shown: @escaping () -> Bool) { self.bridge = bridge }
    func body(content: Content) -> some View { content }
}
#endif
