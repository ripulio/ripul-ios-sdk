#if os(iOS) && !targetEnvironment(macCatalyst)
import Combine
import SwiftUI
import UIKit

/// Opens iOS's sheet on a phone that is a view in an app. iOS would bring that up over the real screen, at full size. Here it
/// opens a clear cover instead, as itself: what is in it is opened, kept up to date and closed as in any sheet, and is laid out
/// on the phone, in a sheet drawn there (`RipulPhoneSheet`).
struct RipulPhoneSheetOpener<Inside: View>: View {
    @Binding var isPresented: Bool
    let layer: RipulPhoneLayer
    /// All of the screen, as a full-screen cover is, and not a sheet.
    var isWhole = false
    let onDismiss: (() -> Void)?
    @ViewBuilder let inside: () -> Inside
    /// iOS's cover is there. It comes before the sheet has risen, and goes once the sheet has gone down.
    @State private var isOpen = false

    var body: some View {
        Color.clear
            .fullScreenCover(isPresented: Binding(get: { isOpen }, set: { if !$0 { isPresented = false } }), onDismiss: onDismiss) {
                if let glass = layer.glass {
                    RipulPhoneSheet(glass: glass, beneath: layer, isWhole: isWhole, isShown: isPresented, pulledDown: { isPresented = false }, inside: inside())
                        .ignoresSafeArea()
                        .presentationBackground(.clear)
                } else {
                    inside()
                }
            }
            .onChange(of: isPresented, initial: true) { _, isAsked in
                if isAsked {
                    still { isOpen = true }
                } else if isOpen {
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(RipulPhoneSheetStage.slide))
                        if !isPresented { still { isOpen = false } }
                    }
                }
            }
    }

    /// The sheet comes and goes by itself. iOS's own slide would take the whole cover with it, out past the phone.
    private func still(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
}

/// How tall a sheet drawn on a phone stands, and whether it may be pulled down: what its contents say of themselves.
struct RipulPhoneSheetAsks: PreferenceKey, Equatable {
    /// The heights it can stand at, as iOS has them. Nil for all of the screen.
    var detents: Set<PresentationDetent>?
    var isHeld = false

    static let defaultValue = RipulPhoneSheetAsks()
    static func reduce(value: inout RipulPhoneSheetAsks, nextValue: () -> RipulPhoneSheetAsks) {
        let next = nextValue()
        value.detents = next.detents ?? value.detents
        value.isHeld = value.isHeld || next.isHeld
    }
}

/// A sheet drawn on a phone that is a view in an app: over the place that phone has, at its scale, cut to its corners.
struct RipulPhoneSheet<Inside: View>: UIViewControllerRepresentable {
    let glass: RipulPhoneGlass
    let beneath: RipulPhoneLayer
    let isWhole: Bool
    let isShown: Bool
    let pulledDown: () -> Void
    let inside: Inside

    func makeUIViewController(context: Context) -> RipulPhoneSheetStage {
        let stage = RipulPhoneSheetStage(glass: glass, beneath: beneath, isWhole: isWhole)
        stage.show(dressed(stage, context.environment))
        return stage
    }

    func updateUIViewController(_ stage: RipulPhoneSheetStage, context: Context) {
        stage.pulledDown = pulledDown
        stage.show(dressed(stage, context.environment))
        stage.isShown = isShown
    }

    /// All that the cover has, how to close it too. Which phone it is on comes from UIKit, and is not among the rest.
    private func dressed(_ stage: RipulPhoneSheetStage, _ environment: EnvironmentValues) -> AnyView {
        AnyView(inside
            .environment(\.ripulPhone, stage.setup)
            .environment(\.ripulPhoneLayer, stage.layer)
            .environment(\.self, environment)
            .onPreferenceChange(RipulPhoneSheetAsks.self) { [weak stage] asks in MainActor.assumeIsolated { stage?.asks = asks } })
    }
}

/// The phone's screen once more, over the phone: gone dim, a sheet on it, and over the sheet whatever that opens over everything.
@MainActor
final class RipulPhoneSheetStage: UIViewController, UIGestureRecognizerDelegate {
    /// How long it is in coming and going, as iOS's is.
    static let slide = 0.4

    let layer = RipulPhoneLayer()
    var pulledDown: () -> Void = {}
    var asks = RipulPhoneSheetAsks.defaultValue { didSet { if asks != oldValue { settle(animated: hasAppeared) } } }
    var isShown = false {
        didSet {
            guard isShown != oldValue else { return }
            // What opens next opens over this sheet, until it is on its way down.
            if isShown { beneath?.over = layer } else if beneath?.over === layer { beneath?.over = nil }
            if hasAppeared { settle(animated: true) }
        }
    }

    private weak var glass: RipulPhoneGlass?
    private weak var beneath: RipulPhoneLayer?
    private let isWhole: Bool
    private let screen = RipulPhoneGlass(), dim = UIView(), panel = UIView(), grip = UIView()
    private let host = UIHostingController(rootView: AnyView(EmptyView()))
    private let over: UIHostingController<RipulPhoneCovers>
    private var hasAppeared = false
    /// At its full height, of the two it has.
    private var isTall = false
    /// How far a finger has it down.
    private var pull: CGFloat = 0
    private var listens: AnyCancellable?

    init(glass: RipulPhoneGlass, beneath: RipulPhoneLayer, isWhole: Bool) {
        (self.glass, self.beneath, self.isWhole) = (glass, beneath, isWhole)
        over = UIHostingController(rootView: RipulPhoneCovers(layer: layer))
        super.init(nibName: nil, bundle: nil)
        layer.glass = screen
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    /// The phone it is on, as that tells its app.
    var setup: RipulPhoneSetup { glass?.app?.traitCollection[RipulPhoneTrait.self] ?? RipulPhoneSetup() }

    func show(_ inside: AnyView) { host.rootView = inside }

    // MARK: - What it is made of

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        screen.clipsToBounds = true
        screen.layer.cornerCurve = .continuous
        view.addSubview(screen)
        dim.backgroundColor = .black // theme-exempt: what iOS dims a page with, under a sheet
        dim.alpha = 0
        dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(putAway)))
        screen.addSubview(dim)
        panel.clipsToBounds = true
        panel.layer.cornerCurve = .continuous
        screen.addSubview(panel)
        put(host, in: panel)
        grip.backgroundColor = .tertiaryLabel // theme-exempt: iOS's own grip
        grip.layer.cornerRadius = 2.5
        grip.isUserInteractionEnabled = false
        panel.addSubview(grip)
        put(over, in: screen)
        over.view.backgroundColor = .clear
        over.view.isUserInteractionEnabled = false
        listens = layer.$covers.sink { [weak self] covers in self?.over.view.isUserInteractionEnabled = !covers.isEmpty }
        let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged))
        drag.delegate = self
        panel.addGestureRecognizer(drag)
        dress()
    }

    private func put(_ child: UIViewController, in view: UIView) {
        addChild(child)
        child.view.frame = view.bounds
        child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(child.view)
        child.didMove(toParent: self)
    }

    /// Told what the phone tells its own app; and a sheet that it lies over that, as iOS tells one. A cover is a page of its own.
    private func dress() {
        guard let told = glass?.app?.traitCollection else { return }
        for one in [host, over] as [UIViewController] {
            one.overrideUserInterfaceStyle = told.userInterfaceStyle
            one.traitOverrides[RipulPhoneTrait.self] = setup
            one.traitOverrides.horizontalSizeClass = told.horizontalSizeClass
            one.traitOverrides.verticalSizeClass = told.verticalSizeClass
        }
        let level: UIUserInterfaceLevel = isWhole ? .base : .elevated
        host.traitOverrides.userInterfaceLevel = level
        panel.overrideUserInterfaceStyle = told.userInterfaceStyle
        panel.backgroundColor = .systemBackground.resolvedColor(with: UITraitCollection { $0.userInterfaceStyle = told.userInterfaceStyle; $0.userInterfaceLevel = level }) // theme-exempt: iOS's own sheet
    }

    // MARK: - Where it stands

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        settle(animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasAppeared else { return }
        hasAppeared = true
        settle(animated: true)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        // The phone has its new place once the page under this has been laid out.
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.view.setNeedsLayout() }
    }

    private func settle(animated: Bool) {
        guard isViewLoaded, let glass, glass.window != nil, glass.bounds.width > 0 else { return }
        let place = glass.convert(glass.bounds, to: view), scale = place.width / glass.bounds.width
        screen.transform = .identity
        screen.bounds = glass.bounds
        screen.center = CGPoint(x: place.midX, y: place.midY)
        screen.transform = CGAffineTransform(scaleX: scale, y: scale)
        screen.layer.cornerRadius = glass.layer.cornerRadius
        dim.frame = screen.bounds
        over.view.frame = screen.bounds
        let stands = frame()
        let isUp = isShown && hasAppeared
        panel.bounds = CGRect(origin: .zero, size: stands.frame.size)
        panel.layer.cornerRadius = stands.corner
        panel.layer.maskedCorners = stands.isAtFoot ? [.layerMinXMinYCorner, .layerMaxXMinYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        grip.frame = CGRect(x: (stands.frame.width - 36) / 2, y: 5, width: 36, height: 5)
        grip.isHidden = stands.corner == 0
        host.view.frame = panel.bounds
        keepClear(stands)
        let move = { [self] in
            panel.center = CGPoint(x: stands.frame.midX, y: isUp ? stands.frame.midY + pull : screen.bounds.height + stands.frame.height / 2)
            dim.alpha = isUp ? (view.traitCollection.userInterfaceStyle == .dark ? 0.48 : 0.2) : 0
        }
        if animated { UIView.animate(springDuration: Self.slide, bounce: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: move) } else { move() }
    }

    /// As iOS has it: all of a screen that is on its side; a card in the middle of a wide one; else up from the foot, as tall
    /// as it says it is and no taller than up to the clock, its corners 38 (measured on an iPhone 16, iOS 27.0).
    private func frame() -> (frame: CGRect, corner: CGFloat, isAtFoot: Bool) {
        let setup = setup, whole = CGRect(origin: .zero, size: setup.size), insets = setup.insets
        if isWhole || setup.isCompactHeight { return (whole, 0, true) }
        if !setup.isCompactWidth {
            let size = CGSize(width: min(whole.width - 80, 580), height: min(whole.height - insets.top - insets.bottom - 40, 700))
            return (CGRect(x: (whole.width - size.width) / 2, y: (whole.height - size.height) / 2, width: size.width, height: size.height), 38, false)
        }
        let most = whole.height - insets.top
        var height = most
        if let detents = asks.detents, !detents.isEmpty, !(isTall && detents.contains(.large)), detents != [.large] {
            height = detents.contains(.medium) ? whole.height / 2 : min(most, host.sizeThatFits(in: CGSize(width: whole.width, height: most)).height + insets.bottom)
        }
        return (CGRect(x: 0, y: whole.height - height, width: whole.width, height: height), 38, true)
    }

    /// The room the phone keeps clear at the edges its sheet comes to, whatever of the real screen's reaches this far.
    private func keepClear(_ stands: (frame: CGRect, corner: CGFloat, isAtFoot: Bool)) {
        let insets = setup.insets, isWhole = stands.corner == 0
        let want = UIEdgeInsets(top: isWhole ? insets.top : 0, left: isWhole ? insets.left : 0, bottom: stands.isAtFoot ? insets.bottom : 0, right: isWhole ? insets.right : 0)
        let have = host.view.safeAreaInsets, own = host.additionalSafeAreaInsets
        let more = UIEdgeInsets(top: want.top - have.top + own.top, left: want.left - have.left + own.left, bottom: want.bottom - have.bottom + own.bottom, right: want.right - have.right + own.right)
        if more != own { host.additionalSafeAreaInsets = more }
    }

    // MARK: - Pulled down

    @objc private func putAway() { if !asks.isHeld, !isWhole { pulledDown() } }

    /// By its head, where nothing else is to be moved.
    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let drag = gesture as? UIPanGestureRecognizer else { return true }
        guard !isWhole else { return false }
        let going = drag.velocity(in: panel)
        return drag.location(in: panel).y < 64 && abs(going.y) > abs(going.x)
    }

    @objc private func dragged(_ drag: UIPanGestureRecognizer) {
        let gone = drag.translation(in: screen).y, hasTwo = asks.detents.map { $0.count > 1 && $0.contains(.large) } ?? false
        switch drag.state {
        case .changed:
            pull = gone > 0 ? (asks.isHeld ? gone * 0.15 : gone) : gone * 0.1
            settle(animated: false)
        case .ended, .cancelled, .failed:
            let speed = drag.velocity(in: screen).y
            pull = 0
            if hasTwo, !isTall, gone < -40 || speed < -500 { isTall = true } else if hasTwo, isTall, gone > 60 || speed > 500 { isTall = false } else if drag.state == .ended, !asks.isHeld, gone > 140 || speed > 900 { return pulledDown() }
            settle(animated: true)
        default: break
        }
    }
}
#endif
