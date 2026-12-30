#if os(iOS) && !targetEnvironment(macCatalyst)
import Combine
import SwiftUI
import UIKit

/// What something is that opens on a phone that is a view in an app. Where it then stands is iOS's own (`RipulPhoneStand`).
package enum RipulPhoneStance {
    case sheet
    /// A full-screen cover.
    case whole
    case alert
    /// A pop-over: where what opened it is on the phone, asked as it opens; the sides of that it may be on; and whether it is a
    /// sheet where none has room for all of it.
    case popover(() -> CGRect?, sides: [RipulPhoneStand.Side], orSheet: Bool)

    /// How long it is in coming and going.
    var slide: Double {
        switch self {
        case .sheet, .whole, .popover(_, _, true): 0.4
        case .alert, .popover: 0.25
        }
    }

    var isWhole: Bool { if case .whole = self { true } else { false } }
    var isPopover: Bool { if case .popover = self { true } else { false } }
    /// Comes and goes where it stands.
    var staysPut: Bool { switch self { case .sheet, .whole: false; case .alert, .popover: true } }
}

/// Opens iOS's sheet on a phone that is a view in an app, or whatever else it opens over everything. iOS would bring that up
/// over the real screen, at full size. Here it opens a clear cover instead, as itself: what is in it is opened, kept up to date
/// and closed as in any sheet, and is laid out on the phone, as iOS would have it there (`RipulPhoneSheet`).
package struct RipulPhoneSheetOpener<Inside: View>: View {
    @Binding package var isPresented: Bool
    package let layer: RipulPhoneLayer
    package var stance: RipulPhoneStance = .sheet
    package let onDismiss: (() -> Void)?
    @ViewBuilder package let inside: () -> Inside
    /// iOS's cover is there. It comes before the sheet has risen, and goes once the sheet has gone down.
    @State private var isOpen = false

    package var body: some View {
        Color.clear
            .fullScreenCover(isPresented: Binding(get: { isOpen }, set: { if !$0 { isPresented = false } }), onDismiss: onDismiss) {
                if let glass = layer.glass {
                    RipulPhoneSheet(glass: glass, beneath: layer, stance: stance, isShown: isPresented, pulledDown: { isPresented = false }, inside: inside())
                        .ignoresSafeArea()
                        .overlay(alignment: .bottom) { if !stance.staysPut { layer.foot?() } }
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
                        try? await Task.sleep(for: .seconds(stance.slide))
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

    package init(
        isPresented: Binding<Bool>,
        layer: RipulPhoneLayer,
        stance: RipulPhoneStance = .sheet,
        onDismiss: (() -> Void)?,
        @ViewBuilder inside: @escaping () -> Inside
    ) {
        self._isPresented = isPresented
        self.layer = layer
        self.stance = stance
        self.onDismiss = onDismiss
        self.inside = inside
    }
}

/// How tall a sheet drawn on a phone stands, and whether it may be pulled down: what its contents say of themselves.
package struct RipulPhoneSheetAsks: PreferenceKey, Equatable {
    /// The heights it can stand at, as iOS has them. Nil for all of the screen.
    package var detents: Set<PresentationDetent>?
    package var isHeld = false

    package static let defaultValue = RipulPhoneSheetAsks()
    package static func reduce(value: inout RipulPhoneSheetAsks, nextValue: () -> RipulPhoneSheetAsks) {
        let next = nextValue()
        value.detents = next.detents ?? value.detents
        value.isHeld = value.isHeld || next.isHeld
    }

    package init(detents: Set<PresentationDetent>? = nil, isHeld: Bool = false) {
        self.detents = detents
        self.isHeld = isHeld
    }
}

/// A sheet drawn on a phone that is a view in an app: over the place that phone has, at its scale, cut to its corners.
struct RipulPhoneSheet<Inside: View>: UIViewControllerRepresentable {
    let glass: RipulPhoneGlass
    let beneath: RipulPhoneLayer
    let stance: RipulPhoneStance
    let isShown: Bool
    let pulledDown: () -> Void
    let inside: Inside

    func makeUIViewController(context: Context) -> RipulPhoneSheetStage {
        let stage = RipulPhoneSheetStage(glass: glass, beneath: beneath, stance: stance)
        stage.show(dressed(stage, context.environment))
        return stage
    }

    func updateUIViewController(_ stage: RipulPhoneSheetStage, context: Context) {
        stage.pulledDown = pulledDown
        // On its way out it is as it was.
        if isShown { stage.show(dressed(stage, context.environment)) }
        stage.isShown = isShown
    }

    /// All that the cover has, how to close it too. Which phone it is on comes from UIKit, and is not among the rest.
    private func dressed(_ stage: RipulPhoneSheetStage, _ environment: EnvironmentValues) -> AnyView {
        AnyView(inside
            .environment(\.ripulPhone, stage.setup)
            .modifier(RipulPhoneLayerSaid(layer: stage.layer))
            .modifier(RipulPhoneBubble.Room())
            .environmentObject(stage.bubble)
            // One that stands as big as it is stands anew when that changes.
            .onGeometryChange(for: CGSize.self, of: \.size) { [weak stage] _ in stage?.view.setNeedsLayout() }
            .environment(\.self, environment)
            .onPreferenceChange(RipulPhoneSheetAsks.self) { [weak stage] asks in MainActor.assumeIsolated { stage?.asks = asks } })
    }
}

/// What a sheet or an alert is on. The room round it for its shadow is not it: a tap there is a tap beside it.
private final class Panel: UIView {
    var room: CGFloat = 0
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: room, dy: room).contains(point) }
}

private extension CGSize {
    func less(_ part: CGFloat) -> CGSize { CGSize(width: width - part, height: height - part) }
}

/// The phone's screen once more, over the phone: gone dim, a sheet on it, and over the sheet whatever that opens over everything.
@MainActor
final class RipulPhoneSheetStage: UIViewController, UIGestureRecognizerDelegate {
    let layer = RipulPhoneLayer()
    let bubble = RipulPhoneBubble()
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
    private var stance: RipulPhoneStance
    private let screen = RipulPhoneGlass(), dim = UIView(), panel = Panel(), ground = UIVisualEffectView(effect: nil), grip = UIView()
    private let host = UIHostingController(rootView: AnyView(EmptyView()))
    private let over: UIHostingController<RipulPhoneCovers>
    private var hasAppeared = false
    /// At its full height, of the two it has.
    private var isTall = false
    /// Where what opened a pop-over is.
    private var opener: CGRect?
    /// A pop-over there was no room for is a sheet as tall as it is.
    private var ownHeight: CGFloat?
    /// Down to the top of a keyboard.
    private let foot = UIView()
    /// How far a finger has it down.
    private var pull: CGFloat = 0
    private var listens: AnyCancellable?

    init(glass: RipulPhoneGlass, beneath: RipulPhoneLayer, stance: RipulPhoneStance) {
        (self.glass, self.beneath, self.stance) = (glass, beneath, stance)
        over = UIHostingController(rootView: RipulPhoneCovers(layer: layer))
        super.init(nibName: nil, bundle: nil)
        layer.glass = screen
        if stance.staysPut { bubble.room = RipulPhoneBubble.shadow }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    /// The phone it is on, as that tells its app.
    var setup: RipulPhoneSetup { glass?.app?.traitCollection[RipulPhoneTrait.self] ?? RipulPhoneSetup() }

    func show(_ inside: AnyView) { host.rootView = inside }

    // MARK: - What it is made of

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        // Follows the keyboard, and so has this laid out again as one comes and goes.
        foot.isUserInteractionEnabled = false
        foot.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(foot)
        NSLayoutConstraint.activate([foot.topAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor), foot.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                                     foot.leadingAnchor.constraint(equalTo: view.leadingAnchor), foot.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        screen.clipsToBounds = true
        screen.layer.cornerCurve = .continuous
        view.addSubview(screen)
        dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(putAway)))
        screen.addSubview(dim)
        panel.layer.cornerCurve = .continuous
        screen.addSubview(panel)
        ground.isUserInteractionEnabled = false
        panel.addSubview(ground)
        put(host, in: panel)
        host.view.backgroundColor = .clear
        grip.backgroundColor = .tertiaryLabel // theme-exempt: iOS's own grip
        grip.layer.cornerRadius = 2.5
        grip.isUserInteractionEnabled = false
        panel.addSubview(grip)
        if case .popover(let place, _, _) = stance { opener = place() }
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
        host.traitOverrides.userInterfaceLevel = stance.isWhole ? .base : .elevated
        panel.overrideUserInterfaceStyle = told.userInterfaceStyle
    }

    /// What it stands on. An alert and a pop-over bring that with them, and a sheet that floats is on glass.
    private func lay(_ stand: RipulPhoneStand) {
        panel.room = bubble.room
        panel.clipsToBounds = !stance.staysPut
        panel.layer.cornerRadius = stance.staysPut ? 0 : stand.foot == 0 ? stand.top : (stand.top + stand.foot) / 2
        panel.layer.maskedCorners = stand.foot == 0 ? [.layerMinXMinYCorner, .layerMaxXMinYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        ground.frame = panel.bounds
        let isGlass = stand.floats && !stance.staysPut
        if isGlass, ground.effect == nil {
            if #available(iOS 26.0, *) { ground.effect = UIGlassEffect(style: .regular) } else { ground.effect = UIBlurEffect(style: .systemThickMaterial) }
        } else if !isGlass, ground.effect != nil {
            ground.effect = nil
        }
        let level: UIUserInterfaceLevel = stance.isWhole ? .base : .elevated, style = panel.traitCollection.userInterfaceStyle
        panel.backgroundColor = isGlass || stance.staysPut ? .clear : .systemBackground.resolvedColor(with: UITraitCollection { $0.userInterfaceStyle = style; $0.userInterfaceLevel = level }) // theme-exempt: iOS's own sheet
        grip.frame = CGRect(x: (panel.bounds.width - 36) / 2, y: 5, width: 36, height: 5)
        // Only on one that can stand at another height as well.
        grip.isHidden = stance.staysPut || stance.isWhole || stand.top == 0 || heights.count < 2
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
        // An alert that asks for words has its box in hand.
        if case .alert = stance { Self.box(in: host.view)?.becomeFirstResponder() }
    }

    private static func box(in view: UIView) -> UIView? {
        view is UITextField || view is UITextView ? view : view.subviews.lazy.compactMap(box).first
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
        let stand = stand(), isUp = isShown && hasAppeared
        panel.bounds = CGRect(x: 0, y: 0, width: stand.frame.width / stand.scale + 2 * bubble.room, height: stand.frame.height / stand.scale + 2 * bubble.room)
        lay(stand)
        host.view.frame = panel.bounds
        keepClear(stand)
        let move = { [self] in
            let isPopover = stance.isPopover
            if stance.staysPut {
                panel.center = CGPoint(x: stand.frame.midX, y: stand.frame.midY)
                panel.alpha = isUp ? 1 : 0
                panel.transform = isUp ? .identity : CGAffineTransform(scaleX: isPopover ? 0.85 : 1.1, y: isPopover ? 0.85 : 1.1)
            } else {
                panel.alpha = 1
                panel.transform = CGAffineTransform(scaleX: stand.scale, y: stand.scale)
                panel.center = CGPoint(x: stand.frame.midX, y: isUp ? stand.frame.midY + pull : screen.bounds.height + stand.frame.height / 2)
            }
            // By its colour: a view gone clear itself hears no touches, and a tap beside a pop-over puts it away.
            dim.backgroundColor = .black.withAlphaComponent(isUp && !isPopover ? (host.traitCollection.userInterfaceStyle == .dark ? 0.48 : 0.2) : 0) // theme-exempt: what iOS dims a page with, under a sheet
        }
        if animated { UIView.animate(springDuration: stance.slide, bounce: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: move) } else { move() }
    }

    private var on: RipulPhoneStand.Screen {
        let setup = setup, insets = setup.insets
        var on = RipulPhoneStand.Screen(size: setup.size, top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right,
                                        isCompactWidth: setup.isCompactWidth, isCompactHeight: setup.isCompactHeight)
        let keyboard = screen.convert(CGPoint(x: 0, y: foot.frame.minY), from: view).y
        if keyboard < setup.size.height - insets.bottom { on.keyboard = keyboard }
        return on
    }

    /// The heights it says it can stand at, the least first.
    private var heights: [RipulPhoneStand.Height] {
        if let ownHeight { return [.points(ownHeight)] }
        return (asks.detents ?? []).compactMap(RipulPhoneStand.Height.init).sorted { $0.points(of: 1000) < $1.points(of: 1000) }
    }

    /// As big as it is, without the room round it and its arrow.
    private func size(on: RipulPhoneStand.Screen) -> CGSize {
        let room = 2 * bubble.room, arrow = RipulPhoneStand.arrow
        var size = host.sizeThatFits(in: CGSize(width: on.clear.width - 20 + room, height: on.clear.height + room)).less(room)
        switch bubble.side { case .above, .below: size.height -= arrow; case .before, .after: size.width -= arrow; case nil: break }
        return size
    }

    private func stand() -> RipulPhoneStand {
        let on = on
        switch stance {
        case .whole: return .whole(on: on)
        case .alert: return .alert(on: on, size: size(on: on))
        case .popover(_, let sides, let orSheet):
            let size = size(on: on), stand = RipulPhoneStand.popover(on: on, size: size, from: opener ?? on.clear, sides: sides)
            guard orSheet, !hasAppeared, stand.side == nil || stand.frame.height < size.height else {
                if bubble.side != stand.side { bubble.side = stand.side }
                if bubble.point != stand.point { bubble.point = stand.point }
                return stand
            }
            (stance, ownHeight) = (.sheet, size.height + 8)
            (bubble.side, bubble.room, bubble.isSheet) = (nil, 0, true)
            fallthrough
        case .sheet: return .sheet(on: on, height: isTall ? heights.last : heights.first, display: setup.phone.corner)
        }
    }

    /// The room the phone keeps clear at the edges it comes to, whatever of the real screen's reaches this far.
    private func keepClear(_ stand: RipulPhoneStand) {
        let on = on, isWhole = stand.frame == on.whole, isSheet = !stance.staysPut && on.isCompactWidth
        let want = UIEdgeInsets(top: isWhole ? on.top : 0, left: isSheet ? max(0, on.left - stand.frame.minX) : 0,
                                bottom: isSheet ? on.bottom : 0, right: isSheet ? max(0, on.right - (on.size.width - stand.frame.maxX)) : 0)
        let have = host.view.safeAreaInsets, own = host.additionalSafeAreaInsets
        let more = UIEdgeInsets(top: want.top - have.top + own.top, left: want.left - have.left + own.left, bottom: want.bottom - have.bottom + own.bottom, right: want.right - have.right + own.right)
        if more != own { host.additionalSafeAreaInsets = more }
    }

    // MARK: - Pulled down

    @objc private func putAway() {
        // An alert waits for an answer.
        if case .alert = stance { return }
        if !asks.isHeld, !stance.isWhole { pulledDown() }
    }

    /// By its head, where nothing else is to be moved.
    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let drag = gesture as? UIPanGestureRecognizer else { return true }
        guard case .sheet = stance else { return false }
        let going = drag.velocity(in: panel)
        return drag.location(in: panel).y < 64 && abs(going.y) > abs(going.x)
    }

    @objc private func dragged(_ drag: UIPanGestureRecognizer) {
        let gone = drag.translation(in: screen).y, hasTwo = heights.count > 1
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
