#if os(iOS)
import Combine
import UIKit
import RipulCmsUI

/// Editing on the phone itself: a tap selects a block, a drag moves it, and lines over the page
/// say which. The page under it stays exactly as people see it: nothing in the site knows it is
/// being edited, and the bars, the scrolling and the tabs still work.
@MainActor
final class SitePhoneMarks: UIView, UIGestureRecognizerDelegate {
    private let phone: SitePhone
    private let workspace: SiteWorkspace
    private let selected = Outline(), hovered = Outline(), line = UIView(), invitation = Invitation()
    private var hover: Spot?
    /// A block picked before it was on the page: shown as soon as it is.
    private var awaited: SiteBlockRef?
    /// Part of a block that a tool wants kept in sight once an iPhone's settings are up.
    private var kept: (frame: CGRect, block: SiteBlockRef)?
    /// A page brought up past its own end, so that its last block stands clear of an iPhone's settings.
    private weak var lifted: UIScrollView?
    /// The scroll views the outlined blocks move with.
    private var scrolls: [NSKeyValueObservation] = []
    private var watching: [AnyCancellable] = []
    private var drag: Drag?
    /// Told when something on the page has been laid out or moved.
    var pageMoved: () -> Void = {}

    /// A block, or one of the things in it.
    private struct Spot: Equatable { let ref: SiteBlockRef, part: SitePart? }

    private struct Drag {
        let ref: SiteBlockRef
        let ghost: UIView
        let grip: CGPoint
        var spot: SiteDropSpot?
        var scrolling: CADisplayLink?
    }

    init(phone: SitePhone, workspace: SiteWorkspace) {
        self.phone = phone
        self.workspace = workspace
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true  // a tag's words are not the page's
        backgroundColor = .clear
        layer.zPosition = 50_000  // over the page and what opens on it, under a phone's cutout
        line.backgroundColor = .ripul(.accent)
        line.layer.cornerRadius = 1.5
        line.isHidden = true
        [invitation, hovered, selected, line].forEach(addSubview)
        hovered.isFaint = true
        phone.places.onChange = { [weak self] key in self?.moved(SiteBlockRef(pageId: key.pageId, blockId: key.blockId)) }
        workspace.editor.$selection.combineLatest(workspace.editor.$selectedPart).removeDuplicates(by: ==).receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            let editor = workspace.editor
            // Picked in a list, and not by a tap here: what it says has still to be read.
            if workspace.active === phone, editor.selection != nil, workspace.seen?.block != editor.selection || workspace.seen?.part != editor.item?.part { workspace.look(on: phone) }
            awaited = workspace.editor.selection
            bringIntoView()
            redraw()
        }.store(in: &watching)
        // A block's tag has its own words on it, and the first block takes the invitation off a new page.
        workspace.editor.$document.receive(on: RunLoop.main).sink { [weak self] _ in self?.redraw() }.store(in: &watching)
        workspace.$seen.map(\.?.frame).removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.redraw() }.store(in: &watching)
        phone.$pageId.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.redraw() }.store(in: &watching)
        #if !targetEnvironment(macCatalyst)
        // An iPhone's settings come up over the foot of the screen, and often over the block they are of.
        // Once it is still: it comes up, and goes up with the keyboard, over many frames.
        workspace.$showsPanel.combineLatest(workspace.$panelTop).removeDuplicates(by: ==).debounce(for: .milliseconds(120), scheduler: RunLoop.main).sink { [weak self] isUp, _ in
            guard let self else { return }
            guard isUp else { kept = nil; letDown(); return }
            awaited = workspace.editor.selection
            bringIntoView()
            if let kept { self.kept = nil; slide(kept.frame, of: kept.block) }
        }.store(in: &watching)
        #endif
        workspace.$tool.map { $0?.id }.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.takeUp() }.store(in: &watching)
        workspace.showing.$asks.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.takeUp() }.store(in: &watching)
        phone.$isFloating.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.takeUp() }.store(in: &watching)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    /// The tool in hand changed: which gestures count, and whose lines are drawn.
    private func takeUp() {
        // A phone that asks who it is has nothing on it to pick, and buttons to press. One over the app is only used.
        let isOpen = !workspace.showing.asks && !phone.isFloating
        isHidden = !isOpen
        tap.isEnabled = workspace.tool != nil && isOpen
        hovering_.isEnabled = workspace.tool != nil && isOpen
        dragging.isEnabled = editsBlocks && isOpen
        hover = nil
        redraw()
    }

    private var editsBlocks: Bool { workspace.tool is SiteBlocksTool }

    /// Over `host`, which holds the phone's screen at its full size.
    func attach(to host: UIView) {
        phone.glass = host
        phone.overlay = self
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        for recognizer in [tap, hovering_, dragging] {
            recognizer.delegate = self
            host.addGestureRecognizer(recognizer)
        }
        takeUp()
        workspace.tool?.appeared(phone, in: workspace)
        workspace.sync?.wire()
    }

    /// Leave the screen as it was: an app goes on being used once its editing is over.
    func detach() {
        end(false)
        [tap, hovering_, dragging].forEach { superview?.removeGestureRecognizer($0) }
        removeFromSuperview()
        phone.places.onChange = nil
        watching = []
        scrolls = []
    }

    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
    private lazy var hovering_ = UIHoverGestureRecognizer(target: self, action: #selector(hovering))
    private lazy var dragging: UIGestureRecognizer = {
        #if targetEnvironment(macCatalyst)
        // A pointer drags at once; the page scrolls by wheel or trackpad, which this never takes.
        return UIPanGestureRecognizer(target: self, action: #selector(dragged))
        #else
        // A finger scrolls, so it holds first.
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(dragged))
        hold.minimumPressDuration = 0.3
        return hold
        #endif
    }()

    // MARK: - Drawing

    private func moved(_ block: SiteBlockRef) {
        pageMoved()
        workspace.tool?.moved(phone, in: workspace)
        if block == awaited { DispatchQueue.main.async { [weak self] in self?.bringIntoView() } }
        if block == workspace.editor.selection || block == hover?.ref { redraw() }
    }

    /// Drawn in the next layout, by when a page being scrolled has moved everything it moves.
    private func redraw() { setNeedsLayout() }

    override func layoutSubviews() {
        super.layoutSubviews()
        invitation.isHidden = !editsBlocks || !workspace.editor.document.isEmpty(phone.pageId)
        invitation.center = CGPoint(x: bounds.midX, y: bounds.midY)
        let picked = editsBlocks ? workspace.editor.selection.map { Spot(ref: $0, part: workspace.editor.item?.part) } : nil
        let other = hover == picked ? nil : hover
        show(selected, around: picked)
        show(hovered, around: other)
        follow([picked, other].compactMap { $0?.ref })
    }

    private func show(_ outline: Outline, around spot: Spot?) {
        outline.show(spot.flatMap(frame), titled: spot.map { spot in
            SiteItem(spot.part, in: workspace.editor.document.block(spot.ref)).map { workspace.title(of: $0, in: spot.ref) } ?? workspace.title(of: spot.ref)
        }, in: bounds)
    }

    /// A card says where it is. Any other thing in a block is where its words were seen, and moves with the block.
    private func frame(of spot: Spot) -> CGRect? {
        if let item = spot.part?.item, let own = phone.frame(of: spot.ref, item: item) { return own }
        guard let block = phone.frame(of: spot.ref) else { return spot.ref.blockId == CmsMasthead.pageBlockId ? phone.barFrame : nil }
        guard let part = spot.part, let seen = workspace.seen, seen.block == spot.ref, seen.part == part, let own = seen.frame, !own.isNull else { return block }
        return own.offsetBy(dx: block.minX, dy: block.minY)
    }

    private var followed: [SiteBlockRef] = []

    /// Outlines move with the page under them.
    private func follow(_ blocks: [SiteBlockRef]) {
        guard blocks != followed || scrolls.isEmpty else { return }
        followed = blocks
        var seen = Set<ObjectIdentifier>()
        scrolls = blocks.flatMap(scrollViews).compactMap { scroll in
            guard seen.insert(ObjectIdentifier(scroll)).inserted else { return nil }
            return scroll.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.redraw() } }
        }
    }

    /// The scroll views around a block, innermost first, no further out than the phone: an iPhone's
    /// desk scrolls too. A CMS page's own stands beside its sections, not over them.
    private func scrollViews(around block: SiteBlockRef) -> [UIScrollView] {
        var out: [UIScrollView] = [], view = phone.places.view(of: .init(pageId: block.pageId, blockId: block.blockId))
        while let here = view, here !== phone.glass {
            if let scroll = here as? UIScrollView ?? (here as? RipulAssociatedScrollViewHost)?.ripulAssociatedScrollView, !out.contains(scroll) { out.append(scroll) }
            view = here.superview
        }
        return out
    }

    // MARK: - Touches

    /// The bars keep their taps, so moving between pages works while editing. So does a menu or a
    /// form that is up: its blocks are not this page's.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let here = view, here !== phone.glass {
            // Its title is the page's to change; its buttons go on working.
            if here is UINavigationBar { return !isBarButton(touch.view, in: here) }
            if here is UITabBar || isTabBarPart(here) { return false }
            view = here.superview
        }
        return true
    }

    private func isBarButton(_ touched: UIView?, in bar: UIView) -> Bool {
        var view = touched
        while let here = view, here !== bar {
            let name = String(describing: type(of: here))
            if name.contains("Button") || (here is UIControl && !name.contains("Title")) { return true }
            view = here.superview
        }
        return false
    }

    /// iOS's bars have classes of their own on each kind of screen. On a wide one what holds the pages
    /// is named for the tab bar too, and is no bar: it is the size of the screen.
    private func isTabBarPart(_ view: UIView) -> Bool {
        guard String(describing: type(of: view)).contains("TabBar") else { return false }
        return view.bounds.width < bounds.width * 0.9 || view.bounds.height < bounds.height * 0.9
    }

    /// What is under the finger waits for the tap, and so never acts on it.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        recognizer is UITapGestureRecognizer && !(other is UIPanGestureRecognizer) && ![tap, hovering_, dragging].contains(other)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        recognizer is UIHoverGestureRecognizer
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard !(recognizer is UITapGestureRecognizer), !(recognizer is UIHoverGestureRecognizer) else { return true }
        return phone.block(at: recognizer.location(in: self)) != nil
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        workspace.activeID = phone.id
        workspace.touched = tap.location(in: self)
        workspace.tool?.tapped(tap.location(in: self), on: phone, in: workspace)
    }

    @objc private func hovering(_ gesture: UIHoverGestureRecognizer) {
        let point = gesture.state == .ended || gesture.state == .cancelled ? nil : gesture.location(in: self)
        guard editsBlocks else { workspace.tool?.hovered(point, on: phone, in: workspace); return }
        let next = point.flatMap(phone.item).map { Spot(ref: $0.block, part: $0.item.map(SitePart.init)) }
        guard next != hover else { return }
        hover = next
        redraw()
    }

    /// What neither the phone's bars cover nor an iPhone's settings, which come up over its foot.
    private var clear: CGRect {
        let clear = bounds.inset(by: UIEdgeInsets(top: 130, left: 0, bottom: 130, right: 0))
        #if !targetEnvironment(macCatalyst)
        if workspace.showsPanel, let top = workspace.panelTop {
            let covered = convert(CGPoint(x: 0, y: top), from: nil).y
            return CGRect(x: clear.minX, y: clear.minY, width: clear.width, height: max(60, min(clear.maxY, covered) - clear.minY))
        }
        #endif
        return clear
    }

    /// A block picked in the outline, or just added, may be further down the page.
    private func bringIntoView() {
        guard editsBlocks, drag == nil, let block = awaited,
              let frame = frame(of: Spot(ref: block, part: block == workspace.editor.selection ? workspace.editor.item?.part : nil)) else { return }
        awaited = nil
        slide(frame, of: block)
    }

    /// Keep this part of a block clear of an iPhone's settings, which are up or about to come.
    func keepInSight(_ frame: CGRect, of block: SiteBlockRef) {
        if workspace.showsPanel, workspace.panelTop != nil { slide(frame, of: block) } else { kept = (frame, block) }
    }

    private func slide(_ frame: CGRect, of block: SiteBlockRef) {
        guard let page = scrollViews(around: block).last else { return }
        var clear = clear
        // The page's own bar may be deeper than most: a title on a line of its own under the buttons.
        let bar = convert(CGPoint(x: 0, y: page.bounds.minY + page.adjustedContentInset.top), from: page).y + 8 - clear.minY
        if bar > 0 { clear = CGRect(x: clear.minX, y: clear.minY + bar, width: clear.width, height: max(60, clear.height - bar)) }
        // Behind an iPhone's settings a sliver of it is no use.
        guard frame.intersection(clear).height < (workspace.showsPanel ? min(frame.height, clear.height / 2) : 1) else { return }
        let (top, end) = ends(of: page)
        var bottom = end
        #if !targetEnvironment(macCatalyst)
        if workspace.showsPanel { bottom = max(end, page.contentSize.height + 12 - clear.maxY) }
        #endif
        let y = min(max(page.contentOffset.y + frame.minY - clear.minY, top), bottom)
        lifted = y > end ? page : nil
        page.setContentOffset(CGPoint(x: page.contentOffset.x, y: y), animated: true)
    }

    /// How far a page scrolls, up and down.
    private func ends(of page: UIScrollView) -> (top: CGFloat, bottom: CGFloat) {
        let top = -page.adjustedContentInset.top
        return (top, max(top, page.contentSize.height + page.adjustedContentInset.bottom - page.bounds.height))
    }

    private func letDown() {
        guard let page = lifted else { return }
        lifted = nil
        let end = ends(of: page).bottom
        if page.contentOffset.y > end { page.setContentOffset(CGPoint(x: page.contentOffset.x, y: end), animated: true) }
    }

    // MARK: - Dragging

    @objc private func dragged(_ gesture: UIGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began: begin(gesture, at: point)
        case .changed: move(to: point)
        case .ended: end(true)
        default: end(false)
        }
    }

    private func begin(_ gesture: UIGestureRecognizer, at point: CGPoint) {
        // A pan has already travelled when it begins: what was pressed is where it started.
        let travel = (gesture as? UIPanGestureRecognizer)?.translation(in: self) ?? .zero
        let start = CGPoint(x: point.x - travel.x, y: point.y - travel.y)
        guard let host = superview, let block = phone.block(at: start), let frame = phone.frame(of: block) else { return }
        workspace.activeID = phone.id
        workspace.editor.selection = block
        let shown = frame.intersection(bounds)
        isHidden = true  // so the picture has no lines on it
        let ghost = host.resizableSnapshotView(from: shown, afterScreenUpdates: false, withCapInsets: .zero) ?? UIView(frame: shown)
        isHidden = false
        ghost.frame = shown
        ghost.alpha = 0.85
        ghost.layer.shadowOpacity = 0.3
        ghost.layer.shadowRadius = 14
        ghost.layer.shadowOffset = CGSize(width: 0, height: 8)
        addSubview(ghost)
        drag = Drag(ref: block, ghost: ghost, grip: CGPoint(x: start.x - shown.minX, y: start.y - shown.minY))
        #if !targetEnvironment(macCatalyst)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
        move(to: point)
    }

    private func move(to point: CGPoint) {
        guard var current = drag else { return }
        current.ghost.frame.origin = CGPoint(x: point.x - current.grip.x, y: point.y - current.grip.y)
        let phone = phone, page = current.ref.pageId
        let spot = SiteDropSpots.nearest(to: point, on: page, of: workspace.editor.document, moving: current.ref) {
            phone.frame(of: SiteBlockRef(pageId: page, blockId: $0))
        }
        #if !targetEnvironment(macCatalyst)
        if let spot, spot != current.spot, current.spot != nil { UISelectionFeedbackGenerator().selectionChanged() }
        #endif
        current.spot = spot
        line.isHidden = spot == nil
        if let spot {
            line.frame = spot.line
            line.alpha = min(spot.line.width, spot.line.height) > 8 ? 0.25 : 1  // the whole of an empty container
            bringSubviewToFront(line)
        }
        let near = point.y < bounds.height * 0.12 || point.y > bounds.height * 0.88
        if near, current.scrolling == nil {
            // Runs only while a drag is held at the edge: the page moves though the finger doesn't.
            current.scrolling = CADisplayLink(target: self, selector: #selector(scrollOn)) // perf-ok: only while a block is held at a phone's top or bottom, where nothing else moves
            current.scrolling?.add(to: .main, forMode: .common)
        } else if !near {
            current.scrolling?.invalidate()
            current.scrolling = nil
        }
        drag = current
    }

    @objc private func scrollOn(_ clock: CADisplayLink) {
        guard let current = drag else { clock.invalidate(); return }
        let point = CGPoint(x: current.ghost.frame.minX + current.grip.x, y: current.ghost.frame.minY + current.grip.y)
        guard let page = scrollViews(around: current.ref).last else { return }
        let step: CGFloat = point.y < bounds.midY ? -7 : 7
        let (top, bottom) = ends(of: page)
        let next = min(max(page.contentOffset.y + step, top), bottom)
        guard next != page.contentOffset.y else { return }
        page.contentOffset.y = next
        move(to: point)
    }

    private func end(_ drops: Bool) {
        guard let current = drag else { return }
        drag = nil
        current.scrolling?.invalidate()
        line.isHidden = true
        if drops, let spot = current.spot {
            workspace.editor.move(current.ref, to: spot.place, at: spot.index, called: workspace.title(of: current.ref))
        }
        UIView.animate(withDuration: 0.18) { current.ghost.alpha = 0 } completion: { _ in current.ghost.removeFromSuperview() }
        redraw()
    }
}

/// On a page with nothing on it: what to do about that. The tap is the page's (`SiteBlocksTool`).
private final class Invitation: UIView {
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 230, height: 118))
        let symbol = UIImageView(image: UIImage(systemName: "plus.circle.fill", withConfiguration: UIImage.SymbolConfiguration(textStyle: .title1)))
        symbol.tintColor = .ripul(.accent)
        symbol.contentMode = .scaleAspectFit
        let words = UILabel()
        words.text = "Add the first block"
        words.font = .ripul(.headline)
        words.textColor = .ripul(.accent)
        let stack = UIStackView(arrangedSubviews: [symbol, words])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.frame = bounds.insetBy(dx: 0, dy: 24)
        addSubview(stack)
        let dashes = CAShapeLayer()
        dashes.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerRadius: 18).cgPath
        dashes.fillColor = UIColor.ripul(.accent).withAlphaComponent(0.08).cgColor
        dashes.strokeColor = UIColor.ripul(.accent).cgColor
        dashes.lineWidth = 1.5
        dashes.lineDashPattern = [6, 5]
        layer.insertSublayer(dashes, at: 0)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }
}

/// A line around a block with its name on a tag, above it or just inside where there is no room.
private final class Outline: UIView {
    private let tag_ = UILabel(), pill = UIView()
    var isFaint = false {
        didSet {
            layer.borderWidth = isFaint ? 1 : 2
            alpha = isFaint ? 0.7 : 1
        }
    }

    init() {
        super.init(frame: .zero)
        isHidden = true
        layer.borderWidth = 2
        layer.cornerCurve = .continuous
        layer.cornerRadius = 6
        pill.layer.cornerRadius = 4
        tag_.font = .ripul(.caption2)
        tag_.textColor = .white // theme-exempt: words on the accent, as a selection's tag is everywhere
        pill.addSubview(tag_)
        addSubview(pill)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    func show(_ block: CGRect?, titled title: String?, in screen: CGRect) {
        guard let block, block.intersects(screen) else { isHidden = true; return }
        isHidden = false
        frame = block.insetBy(dx: -2, dy: -2)
        layer.borderColor = UIColor.ripul(.accent).cgColor
        pill.backgroundColor = .ripul(.accent)
        pill.isHidden = title?.isEmpty ?? true
        tag_.text = title
        let size = tag_.sizeThatFits(CGSize(width: 220, height: 20))
        let width = min(size.width, max(40, min(220, screen.width - 24))) + 10, height = size.height + 4
        let above = block.minY - height - 6 > 48
        pill.frame = CGRect(x: max(0, -frame.minX + 4), y: above ? -height - 2 : 4, width: width, height: height)
        tag_.frame = CGRect(x: 5, y: 2, width: width - 10, height: size.height)
    }
}
#endif
