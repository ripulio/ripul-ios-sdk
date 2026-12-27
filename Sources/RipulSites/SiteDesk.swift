#if targetEnvironment(macCatalyst)
import Combine
import SwiftUI
import UIKit
import RipulAgentCore

/// The Mac's desk: a site's phones side by side on a canvas that pans and zooms. Each is a real
/// `RipulPhoneWindow` running the site, so all of them work at once, and all show the same draft.
struct SiteDesk: UIViewRepresentable {
    @ObservedObject var workspace: SiteWorkspace
    /// What the bar last asked for. The desk keeps its own zoom, since a pinch changes it too.
    let request: SiteDeskRequest
    let zoomed: (CGFloat) -> Void
    let isShown: Bool
    /// The desk's place in the app's window. SwiftUI moves it without telling the view inside.
    let place: CGRect

    func makeUIView(context: Context) -> SiteDeskView { SiteDeskView(workspace: workspace, onZoom: zoomed) }

    func updateUIView(_ desk: SiteDeskView, context: Context) { desk.update(request, isShown: isShown, place: place) }

    static func dismantleUIView(_ desk: SiteDeskView, coordinator: ()) { desk.close() }
}

struct SiteDeskRequest: Equatable {
    enum Kind: Equatable { case fit, zoom(by: CGFloat) }

    private(set) var kind = Kind.fit
    private(set) var count = 0

    mutating func ask(_ kind: Kind) { (self.kind, count) = (kind, count + 1) }
}

final class SiteDeskView: UIScrollView, UIScrollViewDelegate {
    private let workspace: SiteWorkspace
    private let onZoom: (CGFloat) -> Void
    private let board = UIView()
    private var stands: [SitePhone.ID: SitePhoneStand] = [:]
    private var watching: [AnyCancellable] = []
    private var isShown = true
    private var isClosed = false
    private var cover: RipulPhoneCover?
    private var place = CGRect.zero
    /// A handle is being dragged: the desk stays where it is under it, and settles after.
    var isHeldStill = false {
        didSet { if oldValue, !isHeldStill { layOut() } }
    }
    /// The last request answered; nil until the phones have been shown for the first time.
    private var answered: Int?
    private var deskSize = CGSize.zero
    private var pinchStartZoom: CGFloat = 1
    /// The desk's top left corner on the board, in the phones' own coordinates.
    private var corner = CGPoint.zero

    /// Room around the phones on screen, whatever the zoom: for the titles above and the handles at the corners.
    private let room = UIEdgeInsets(top: 56, left: 28, bottom: 36, right: 48)

    init(workspace: SiteWorkspace, onZoom: @escaping (CGFloat) -> Void) {
        self.workspace = workspace
        self.onZoom = onZoom
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 0.2
        maximumZoomScale = 1.5
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = true
        backgroundColor = .clear
        addSubview(board)
        cover = RipulPhoneCover(over: self) { [weak self] in self?.standWindows() }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedDesk))
        board.addGestureRecognizer(tap)
        // The phones list changes, then each phone's own size and place.
        workspace.$phones.receive(on: RunLoop.main).sink { [weak self] _ in self?.setPhones() }.store(in: &watching)
        workspace.$activeID.receive(on: RunLoop.main).sink { [weak self] _ in self?.order() }.store(in: &watching)
        workspace.$tool.receive(on: RunLoop.main).sink { [weak self] tool in self?.stands.values.forEach { $0.screen?.takesKeyboard = tool == nil } }.store(in: &watching)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    func update(_ request: SiteDeskRequest, isShown: Bool, place: CGRect) {
        self.isShown = isShown
        self.place = place
        if let answered, request.count != answered {
            self.answered = request.count
            setPhones()
            switch request.kind {
            case .fit: showAll(opening: false)
            case .zoom(let by): zoom(to: zoomScale * by, about: CGPoint(x: bounds.midX, y: bounds.midY))
            }
        }
        standWindows()
    }

    /// Zoom, keeping what is at `point` (in the desk) where it is.
    private func zoom(to scale: CGFloat, about point: CGPoint) {
        let previous = zoomScale
        let next = min(maximumZoomScale, max(minimumZoomScale, scale))
        let on = CGPoint(x: (point.x - board.frame.minX) / zoomScale, y: (point.y - board.frame.minY) / zoomScale)
        let from = CGPoint(x: point.x - contentOffset.x, y: point.y - contentOffset.y)
        setZoomScale(next, animated: false)
        workspace.deskZoom = zoomScale
        let low = CGPoint(x: -contentInset.left, y: -contentInset.top)
        let high = CGPoint(x: max(low.x, contentSize.width + contentInset.right - bounds.width), y: max(low.y, contentSize.height + contentInset.bottom - bounds.height))
        contentOffset = CGPoint(x: min(max(on.x * next - from.x, low.x), high.x), y: min(max(on.y * next - from.y, low.y), high.y))
        if next < previous - 0.005 {
            reflowGridForCurrentZoom()
        }
    }

    /// When zooming out gives room for more rows, reflow an auto-arranged desk into a multi-row grid.
    private func reflowGridForCurrentZoom() {
        guard !workspace.hasCustomDeskLayout, workspace.phones.count > 1 else { return }
        let space = bounds.inset(by: room).size
        guard space.width > 0, space.height > 0 else { return }
        workspace.deskViewport = space
        if workspace.arrangeGrid(at: zoomScale) {
            layOut()
            contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        }
    }

    func close() {
        isClosed = true
        stands.values.forEach { $0.close() }
        stands = [:]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != deskSize {
            deskSize = bounds.size
            let space = bounds.inset(by: room).size
            if space.width > 0, space.height > 0 { workspace.deskViewport = space }
            centre()
            if answered == nil, !workspace.phones.isEmpty {
                answered = 0
                setPhones()
                showAll(opening: true)
            } else if answered != nil, !workspace.hasCustomDeskLayout, workspace.phones.count > 1, workspace.arrangeGrid(at: zoomScale) {
                layOut()
            }
        }
        standWindows()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        standWindows()
    }

    // MARK: - The board

    private func setPhones() {
        guard !isClosed else { return }
        for (id, stand) in stands where !workspace.phones.contains(where: { $0.id == id }) {
            stand.close()
            stands[id] = nil
        }
        for phone in workspace.phones where stands[phone.id] == nil {
            let stand = SitePhoneStand(phone: phone, workspace: workspace, desk: self)
            stands[phone.id] = stand
            board.addSubview(stand)
            stand.handles.forEach(addSubview)
        }
        layOut()
        if let active = workspace.active, let stand = stands[active.id] { reveal(stand) }
    }

    /// Move just far enough to show a phone, its top first when the desk is too short for it.
    private func reveal(_ stand: SitePhoneStand) {
        let phone = convert(stand.bounds, from: stand), seen = bounds.inset(by: room)
        func move(_ low: CGFloat, _ high: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat { min(max(0, high - to), low - from) }
        contentOffset = CGPoint(x: contentOffset.x + move(phone.minX, phone.maxX, seen.minX, seen.maxX), y: contentOffset.y + move(phone.minY, phone.maxY, seen.minY, seen.maxY))
    }

    /// Size the board to hold every phone, keeping what is on screen where it is.
    func layOut() {
        guard !isClosed, !workspace.phones.isEmpty else { return }
        let all = SiteDeskLayout.bounds(workspace.phones.map(\.frame)).insetBy(dx: -12, dy: -12)
        let shift = CGPoint(x: (corner.x - all.minX) * zoomScale, y: (corner.y - all.minY) * zoomScale)
        corner = all.origin
        board.frame = CGRect(origin: .zero, size: CGSize(width: all.width * zoomScale, height: all.height * zoomScale))
        contentSize = board.frame.size
        for phone in workspace.phones { stands[phone.id]?.frame = phone.frame.offsetBy(dx: -all.minX, dy: -all.minY) }
        if shift != .zero, answered != nil { contentOffset = CGPoint(x: contentOffset.x + shift.x, y: contentOffset.y + shift.y) }
        centre()
        stands.values.forEach { $0.placeHandles(on: self, zoom: zoomScale) }
        standWindows()
    }

    /// Fewer phones than fill the desk stand in its middle.
    private func centre() {
        guard !isHeldStill else { return }
        let x = max(0, (bounds.width - contentSize.width - room.left - room.right) / 2), y = max(0, (bounds.height - contentSize.height - room.top - room.bottom) / 2)
        let next = UIEdgeInsets(top: y + room.top, left: x + room.left, bottom: y + room.bottom, right: x + room.right)
        if contentInset != next { contentInset = next }
    }

    private func showAll(opening: Bool) {
        let space = bounds.inset(by: room).size
        if space.width > 0, space.height > 0 { workspace.deskViewport = space }
        if !workspace.hasCustomDeskLayout, workspace.phones.count > 1, (!opening || workspace.phones.allSatisfy { abs($0.origin.y) < 1 }) {
            workspace.arrangeGrid()
        }
        layOut()
        guard space.width > 0, space.height > 0, board.bounds.width > 0 else { return }
        let tall = min(1, space.height / board.bounds.height), all = min(tall, space.width / board.bounds.width)
        // Opening a desk of many phones: big enough to work on, the rest a scroll away. Asked to fit, it fits.
        setZoomScale(min(maximumZoomScale, max(minimumZoomScale, opening ? max(all, min(tall, 0.6)) : all)), animated: false)
        workspace.deskZoom = zoomScale
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }

    @objc private func tappedDesk() { workspace.editor.selection = nil }

    /// A pinch on a phone zooms the desk around the fingers.
    func pinched(_ gesture: UIPinchGestureRecognizer) {
        zoom(to: zoomScale * gesture.scale, about: gesture.location(in: self))
        gesture.scale = 1
    }

    // MARK: - Windows over the board

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { board }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        pinchStartZoom = zoomScale
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        workspace.deskZoom = zoomScale
        centre()
        stands.values.forEach { $0.placeHandles(on: self, zoom: zoomScale) }
        standWindows()
        let scale = zoomScale
        DispatchQueue.main.async { [onZoom] in onZoom(scale) }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        workspace.deskZoom = scale
        if scale < pinchStartZoom - 0.005 {
            reflowGridForCurrentZoom()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { standWindows() }

    /// Move each phone's window over its place, in the same turn of the run loop as the board
    /// moved, so the two never come apart.
    func standWindows() {
        guard !isClosed, let app = window, place.width > 0 else {
            stands.values.forEach { $0.screen?.isHidden = true }
            return
        }
        guard cover?.isCovered != true else {
            stands.values.forEach { $0.stepAside() }
            return
        }
        // SwiftUI may not have moved this view yet: the place it gave is the one it is going to.
        let lag = CGPoint(x: place.minX - convert(bounds.origin, to: nil).x, y: place.minY - convert(bounds.origin, to: nil).y)
        for stand in stands.values {
            let frame = stand.convert(stand.bounds, to: nil).offsetBy(dx: lag.x, dy: lag.y)
            stand.stand(at: frame, in: place, scale: zoomScale, on: isShown ? app.windowScene : nil)
        }
    }

    /// The phone in hand stands in front.
    func order() {
        for (index, phone) in workspace.phones.enumerated() {
            let isActive = phone.id == workspace.active?.id
            stands[phone.id]?.screen?.windowLevel = .normal + CGFloat(index + 1) * 0.001 + (isActive ? 0.5 : 0)
            stands[phone.id]?.isActive = isActive
        }
    }
}

/// Where one phone stands on the board: its edge, its title and its corner handle. The screen
/// itself is a window over it.
final class SitePhoneStand: UIView {
    let phone: SitePhone
    private(set) var screen: RipulPhoneWindow?
    private let workspace: SiteWorkspace
    private weak var desk: SiteDeskView?
    private let chassis = CALayer()
    private let title: UIHostingController<SitePhoneTitle>
    private let grip = UIImageView(image: UIImage(systemName: "arrow.up.left.and.arrow.down.right"))
    private var watching: [AnyCancellable] = []
    private var marks: SitePhoneMarks?
    /// The screen as it was, while its window is out of the way.
    private var still: UIView?
    private var start: (origin: CGPoint, size: CGSize) = (.zero, .zero)

    var isActive = false {
        didSet { chassis.borderColor = (isActive ? UIColor.ripul(.accent) : UIColor(white: 0.32, alpha: 1)).cgColor } // theme-exempt: the colour of a phone's edge
    }

    init(phone: SitePhone, workspace: SiteWorkspace, desk: SiteDeskView) {
        self.phone = phone
        self.workspace = workspace
        self.desk = desk
        title = UIHostingController(rootView: SitePhoneTitle(phone: phone, workspace: workspace))
        super.init(frame: phone.frame)
        chassis.backgroundColor = UIColor(white: 0.07, alpha: 1).cgColor // theme-exempt: the colour of a phone's edge
        chassis.borderWidth = 1
        chassis.cornerCurve = .continuous
        chassis.shadowOpacity = 0.28
        chassis.shadowRadius = 24
        chassis.shadowOffset = CGSize(width: 0, height: 12)
        layer.addSublayer(chassis)
        title.view.backgroundColor = .clear
        title.sizingOptions = []
        title.safeAreaRegions = []
        title.view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(moved)))
        grip.tintColor = .secondaryLabel // theme-exempt: drawn on the desk, as the system's own handles are
        grip.contentMode = .center
        grip.isUserInteractionEnabled = true
        grip.accessibilityIdentifier = "Sites.phone.resize"
        grip.addInteraction(UIToolTipInteraction(defaultToolTip: "Drag to resize phone"))
        grip.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(resized)))
        isActive = false
        phone.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.desk?.layOut() }.store(in: &watching)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Its menus are presented by a view controller, so it needs one above it.
        guard title.parent == nil, window != nil else { return }
        var next: UIResponder? = self
        while let here = next, !(here is UIViewController) { next = here.next }
        guard let parent = next as? UIViewController else { return }
        parent.addChild(title)
        title.didMove(toParent: parent)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chassis.frame = bounds.insetBy(dx: -10, dy: -10)
        chassis.cornerRadius = phone.setup.phone.corner + 10
        chassis.shadowPath = UIBezierPath(roundedRect: chassis.bounds, cornerRadius: chassis.cornerRadius).cgPath
        CATransaction.commit()
    }

    /// The title above the phone and the handle at its corner. They stand on the desk beside the
    /// board, not on it, so a zoom moves them and never scales their words.
    var handles: [UIView] { [title.view, grip] }

    func placeHandles(on desk: UIView, zoom: CGFloat) {
        let phone = convert(bounds.insetBy(dx: -10, dy: -10), to: desk)
        title.view.frame = CGRect(x: phone.minX, y: phone.minY - 40, width: phone.width, height: 34).integral
        grip.frame = CGRect(x: phone.maxX - 4, y: phone.maxY - 8, width: 28, height: 28).integral
        setNeedsLayout()
    }

    // MARK: - The phone's window

    func stand(at frame: CGRect, in desk: CGRect, scale: CGFloat, on scene: UIWindowScene?) {
        let shown = frame.intersection(desk)
        guard let scene, !shown.isNull, shown.width > 1, shown.height > 1 else {
            screen?.isHidden = true
            return
        }
        let phoneWindow = screen ?? make(on: scene)
        phoneWindow.overrideUserInterfaceStyle = phone.isDark.map { $0 ? .dark : .light } ?? .unspecified
        phoneWindow.show(phone.setup, centredAt: CGPoint(x: frame.midX, y: frame.midY), scale: scale)
        phoneWindow.visible = shown == frame ? nil : CGRect(x: (shown.minX - frame.minX) / scale, y: (shown.minY - frame.minY) / scale,
                                                            width: shown.width / scale, height: shown.height / scale)
        if phoneWindow.isHidden { phoneWindow.isHidden = false }
        still?.removeFromSuperview()
        still = nil
    }

    /// Something has opened over the desk, and a window would be in front of it: the window goes and
    /// its picture stays.
    func stepAside() {
        guard let screen, !screen.isHidden else { return }
        if let picture = screen.snapshotView(afterScreenUpdates: false) {
            picture.frame = bounds
            picture.layer.cornerRadius = phone.setup.phone.corner
            picture.layer.cornerCurve = .continuous
            picture.clipsToBounds = true
            picture.isUserInteractionEnabled = false
            addSubview(picture)
            still = picture
        }
        screen.isHidden = true
    }

    private func make(on scene: UIWindowScene) -> RipulPhoneWindow {
        let made = RipulPhoneWindow(windowScene: scene)
        made.takesKeyboard = workspace.tool == nil
        made.rootViewController = UIHostingController(rootView: SitePhoneScreen(phone: phone, workspace: workspace))
        let marks = SitePhoneMarks(phone: phone, workspace: workspace)
        marks.attach(to: made)
        self.marks = marks
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        made.addGestureRecognizer(pinch)
        // Which phone is in hand follows the last click, whether or not it is being edited.
        let touch = SiteTouchDown { [weak self] in guard let self, workspace.activeID != phone.id else { return }; workspace.activeID = phone.id }
        made.addGestureRecognizer(touch)
        screen = made
        desk?.order()
        workspace.sync?.wire()
        return made
    }

    func close() {
        watching = []
        title.willMove(toParent: nil)
        title.removeFromParent()
        handles.forEach { $0.removeFromSuperview() }
        screen?.close()
        screen = nil
        removeFromSuperview()
    }

    // MARK: - Moving and resizing

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) { desk?.pinched(gesture) }

    /// How far a drag of a handle has gone, in the phones' own points.
    private func travel(_ gesture: UIPanGestureRecognizer) -> CGPoint {
        let by = gesture.translation(in: desk), zoom = desk?.zoomScale ?? 1
        return CGPoint(x: by.x / zoom, y: by.y / zoom)
    }

    /// Let go: the desk may settle.
    private func hold(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began: desk?.isHeldStill = true
        case .ended, .cancelled, .failed: desk?.isHeldStill = false
        default: break
        }
    }

    @objc private func moved(_ gesture: UIPanGestureRecognizer) {
        defer { hold(gesture) }
        if gesture.state == .began {
            start.origin = phone.origin
            workspace.activeID = phone.id
            workspace.hasCustomDeskLayout = true
        }
        let by = travel(gesture)
        let frame = CGRect(origin: CGPoint(x: start.origin.x + by.x, y: start.origin.y + by.y), size: phone.setup.size)
        let others = workspace.phones.filter { $0.id != phone.id }.map(\.frame)
        phone.origin = SiteDeskLayout.snapped(frame, to: others, within: 10 / (desk?.zoomScale ?? 1))
    }

    @objc private func resized(_ gesture: UIPanGestureRecognizer) {
        defer { hold(gesture) }
        if gesture.state == .began { start.size = phone.setup.size }
        let by = travel(gesture)
        phone.setup = phone.setup.resized(to: CGSize(width: start.size.width + by.x, height: start.size.height + by.y))
    }
}

/// Says a touch began, and takes no part in what it does.
private final class SiteTouchDown: UIGestureRecognizer {
    private let began: () -> Void

    init(_ began: @escaping () -> Void) {
        self.began = began
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        began()
        state = .failed
    }
}
#endif
