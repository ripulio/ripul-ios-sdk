#if os(iOS)
import SwiftUI
import UIKit

/// Image updates have their own observation boundary: a capture must never
/// invalidate the agent screen, composer, or the floating panel's geometry.
@MainActor
final class HostScreenPreviewFrame: ObservableObject {
    @Published var image: UIImage?
}

@MainActor
final class HostScreenPreviewState: NSObject, ObservableObject {
    static let storageKey = "ripul.devAssistantOverlay.hostPreview"
    let store: UserDefaults
    let frame = HostScreenPreviewFrame()
    @Published private(set) var hostSize: CGSize = .zero
    @Published private(set) var hostSafeArea: UIEdgeInsets = .zero
    @Published var isEnabled: Bool {
        didSet {
            store.set(isEnabled, forKey: Self.storageKey + ".enabled")
            reconcileCapture()
        }
    }
    @Published var isCollapsed: Bool {
        didSet {
            store.set(isCollapsed, forKey: Self.storageKey + ".collapsed")
            reconcileCapture()
        }
    }
    private(set) var isAgentExpanded = false
    /// One of the panel's own gestures (move, grip resize, pinch) has it or
    /// just let go: buttons ignore presses meanwhile.
    var gestureHoldsButtons = false
    private var isApplicationActive: Bool
    private let hostWindow: () -> UIWindow?
    private var timer: Timer?
    var isCapturing: Bool { timer != nil }

    init(store: UserDefaults, hostWindow: @escaping () -> UIWindow?) {
        self.store = store
        self.hostWindow = hostWindow
        isEnabled = store.object(forKey: Self.storageKey + ".enabled") as? Bool ?? true
        isCollapsed = store.bool(forKey: Self.storageKey + ".collapsed")
        isApplicationActive = UIApplication.shared.applicationState == .active
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(didBecomeActive),
            name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(willResignActive),
            name: UIApplication.willResignActiveNotification, object: nil)
    }

    deinit { timer?.invalidate() }

    func setAgentExpanded(_ expanded: Bool) {
        isAgentExpanded = expanded
        reconcileCapture()
    }

    func setHostLayout(size: CGSize, safeArea: UIEdgeInsets) {
        if hostSize != size { hostSize = size }
        if hostSafeArea != safeArea { hostSafeArea = safeArea }
    }

    @objc func didBecomeActive() {
        isApplicationActive = true
        reconcileCapture()
    }

    @objc func willResignActive() {
        isApplicationActive = false
        reconcileCapture()
    }

    private var shouldCapture: Bool {
        isEnabled && !isCollapsed && isAgentExpanded && isApplicationActive
    }

    private func reconcileCapture() {
        guard shouldCapture else {
            timer?.invalidate()
            timer = nil
            // Retain the last frame while shrinking into the FAB. Fully hidden
            // or inactive previews release it, and re-opening captures afresh.
            if !isEnabled || !isAgentExpanded || !isApplicationActive { frame.image = nil }
            return
        }
        guard timer == nil else { return }
        captureAndSchedule()
    }

    private func captureAndSchedule() {
        guard shouldCapture else { return }
        let started = CACurrentMediaTime()
        frame.image = hostWindow().flatMap { Self.capture($0) }
        // One small local snapshot per second. Expensive host screens back off
        // to keep capture below roughly 5% of main-thread time. Default run-loop
        // mode also lets scrolling and dragging take priority over refreshes.
        let delay = max(1, (CACurrentMediaTime() - started) * 20)
        let next = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timer = nil
                self?.captureAndSchedule()
            }
        }
        next.tolerance = delay * 0.2
        timer = next
        RunLoop.main.add(next, forMode: .default)
    }

    /// Draw only the actual host window, even when SDK chrome is key and fully
    /// covers it. No view reparenting, input forwarding, network, or attachment.
    static func capture(_ window: UIWindow, maxDimension: CGFloat = 1000) -> UIImage? {
        guard !RipulChrome.isRipulWindow(window), !window.isHidden,
              window.bounds.width > 0, window.bounds.height > 0 else { return nil }
        let scale = min(window.screen.scale, maxDimension / max(window.bounds.width, window.bounds.height))
        let size = CGSize(width: window.bounds.width * scale, height: window.bounds.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var rendered = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            rendered = window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false)
        }
        return rendered ? image : nil
    }
}

@available(iOS 26.0, *)
struct HostScreenPreviewMenu: View {
    @ObservedObject var state: HostScreenPreviewState

    var body: some View {
        Toggle(isOn: $state.isEnabled) {
            Label("Host screen preview", systemImage: "pip")
        }
        .uiKitIdentifier("RipulDevConsole.hostPreview.toggle")
    }
}

@available(iOS 26.0, *)
private struct HostScreenPreviewImage: View {
    @ObservedObject var frame: HostScreenPreviewFrame

    var body: some View {
        Group {
            if let image = frame.image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "rectangle.slash")
                    Text("Preview unavailable").font(.ripul(.caption))
                }
                .foregroundStyle(.ripul(.textSecondary))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Host screen preview, view only")
    }
}

@available(iOS 26.0, *)
private struct HostScreenPreviewView: View {
    @ObservedObject var state: HostScreenPreviewState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            if state.isEnabled, geometry.size.width > 0, geometry.size.height > 0 {
                let sourceSize = state.hostSize == .zero ? geometry.size : state.hostSize
                let ratio = sourceSize.width / max(1, sourceSize.height)
                RipulFloatingPanel(
                    storageKey: HostScreenPreviewState.storageKey,
                    defaultSize: CGSize(width: sourceSize.width * 0.5, height: sourceSize.height * 0.5),
                    minSize: CGSize(width: 120, height: 120 / ratio),
                    showsResizeGrip: !state.isCollapsed,
                    store: state.store,
                    aspectRatio: ratio,
                    contentInsets: UIEdgeInsets(top: 52, left: 0, bottom: 88, right: 0),
                    avoidsKeyboard: false,
                    movesToWindowEdges: true,
                    keepsTrailingEdge: true,
                    pinchesToResize: !state.isCollapsed
                ) { size in
                    // The panel hugs its content and keeps the expanded size,
                    // so minimising never overwrites the resize setting.
                    let width = max(56, min(size.width, geometry.size.width, max(56, geometry.size.height * ratio)))
                    // Minimises into the button at its top-right, as the simulator and browser panels do.
                    FloatingPanelCollapse(collapsed: state.isCollapsed, expanded: CGSize(width: width, height: width / ratio),
                                          animation: reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.88)) {
                        ZStack(alignment: .topTrailing) {
                            HostScreenPreviewImage(frame: state.frame)
                                .background(Color.ripul(.canvas)) // theme-mapping: unchanged, moved into the collapse helper
                            Button { if !state.gestureHoldsButtons { state.isCollapsed = true } } label: {
                                Image(systemName: "minus")
                                    .font(.ripulIcon(size: 13, weight: .semibold)) // theme-mapping: drawn a touch smaller, as the simulator panel's (14 Oct 2026)
                                    .frame(width: 36, height: 36)
                                    .glassEffect(.regular.interactive(), in: Circle())
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(4)
                            .accessibilityLabel("Minimise host screen preview")
                            .uiKitIdentifier("RipulDevConsole.hostPreview.minimize")
                        }
                        .frame(width: width, height: width / ratio)
                        // scroll-ok: single host screen preview frame
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18))
                        .shadow(color: Color.ripul(system: .black).opacity(0.18), radius: 10, y: 3) // theme-mapping: the panel's shadow unchanged, now on the panel and its minimised button apart
                    } minimised: {
                        Button { if !state.gestureHoldsButtons { state.isCollapsed = false } } label: {
                            Image(systemName: "pip")
                                .font(.ripulIcon(size: 22, weight: .medium)) // theme-mapping: unchanged, moved into the collapse helper
                                .frame(width: 56, height: 56)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Expand host screen preview")
                        .uiKitIdentifier("RipulDevConsole.hostPreview.expand")
                        .clipShape(Circle())
                        .glassEffect(.regular, in: Circle())
                        .shadow(color: Color.ripul(system: .black).opacity(0.18), radius: 10, y: 3) // theme-mapping: the panel's shadow unchanged, now on the panel and its minimised button apart
                    }
                }
                .onGesture { [state] in state.gestureHoldsButtons = $0 }
                .id(ratio)
            }
        }
        .ignoresSafeArea()
    }
}

/// SwiftUI hosting backgrounds cover the whole overlay. Let the shared panel
/// root decide which touches it owns. Filtering SwiftUI's provisional hit by
/// ancestry can reject visible buttons and send their taps to the agent below.
final class HostScreenPreviewPassthroughView: UIView {
    /// The panel's root, which says when it arrives (`RipulFloatingPanelRootView`).
    /// Searched for instead, every touch anywhere in the app walked all of this
    /// overlay's views first, in the frame it landed in (part of a 22 ms touch on the
    /// iPhone 17 Pro Max, 14 November 2026).
    weak var panel: RipulFloatingPanelRootView?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let panel, panel.window != nil, panel.window === window else { return nil }
        // Shown all the way up: a hidden or clear ancestor keeps its touches.
        var view: UIView? = panel
        while let current = view, current !== self {
            guard !current.isHidden, current.alpha > 0.01, current.isUserInteractionEnabled else { return nil }
            view = current.superview
        }
        guard view === self else { return nil }
        return panel.hitTest(panel.convert(point, from: self), with: event)
    }
}

@available(iOS 26.0, *)
final class HostScreenPreviewController: UIViewController {
    let state: HostScreenPreviewState

    init(state: HostScreenPreviewState) {
        self.state = state
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() { view = HostScreenPreviewPassthroughView() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: HostScreenPreviewView(state: state).ripulThemeRoot())
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        state.setHostLayout(size: view.bounds.size, safeArea: view.window?.safeAreaInsets ?? view.safeAreaInsets)
    }
}
#endif
