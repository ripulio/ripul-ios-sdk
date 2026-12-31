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
    /// The other cards that are drawn with the design that is picked: they change with it.
    private var alike: [Outline] = []
    private var hover: Spot?
    /// What is picked is on the page only while it is changed. And it has been asked for, and isn't there yet.
    private var guest: SiteOnPage.Guest?, awaitsGuest = false
    /// The cards that are on the page may have changed since they were last counted.
    private var isStale = false, counted: (block: SiteBlockRef?, cards: Int?)
    /// A block picked before it was on the page: shown as soon as it is.
    private var awaited: SiteBlockRef?
    /// Part of a block that a tool wants kept in sight once an iPhone's settings are up.
    private var kept: (frame: CGRect, block: SiteBlockRef)?
    /// A page brought up past its own end, so that its last block stands clear of an iPhone's settings.
    private weak var lifted: UIScrollView?
    /// The scroll views the outlined blocks move with.
    private var scrolls: [NSKeyValueObservation] = []
    private var watching: [AnyCancellable] = []
    /// The site as it runs here, listened to for rows that come: a card that waits for some may turn out not to show, and nothing moves.
    private weak var heard: CmsRuntime?
    private var hearing: AnyCancellable?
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
        // A form's own goes by the page it is over.
        phone.places.onChange = { [weak self] key in self?.moved(SiteBlockRef(pageId: CmsBlockPlaces.form(ofBlock: key.blockId) == nil ? key.pageId : phone.pageId, blockId: key.blockId)) }
        workspace.editor.$selection.combineLatest(workspace.editor.$selectedPart).removeDuplicates(by: ==).receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            let editor = workspace.editor
            // Picked in a list, and not by a tap here: what it says has still to be read.
            if workspace.active === phone, editor.selection != nil, workspace.seen?.block != editor.selection || workspace.seen?.part != editor.item?.part { workspace.look(on: phone) }
            hold()
            awaited = workspace.editor.selection
            bringIntoView()
            redraw()
        }.store(in: &watching)
        // A block's tag has its own words on it, and the first block takes the invitation off a new page.
        workspace.editor.$document.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.isStale = true
            self?.redraw()
        }.store(in: &watching)
        // Another card stands for its design now.
        workspace.$turned.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, workspace.active === phone else { return }
            awaited = workspace.editor.selection
            hold()
            bringIntoView()
            redraw()
        }.store(in: &watching)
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
        hold()
        redraw()
    }

    /// What is picked stays on the page while it is changed.
    private func hold() {
        // One that is only used, over the app, shows what everybody sees.
        if isHidden { phone.places.hold(nil) } else { workspace.hold(on: phone) }
        awaitsGuest = phone.places.held.map { !isDrawn($0) } ?? false
        isStale = true
    }

    private func isDrawn(_ held: CmsBlockPlaces.Held) -> Bool {
        guard let ref = workspace.editor.selection else { return false }
        if ref.form != nil { return workspace.editor.document.block(ref).map { phone.frame(of: ref, workspace.editor.item?.part, in: $0) != nil } ?? false }
        return held.item.map { !phone.frames(of: ref, item: $0.index, kind: $0.kind).isEmpty } ?? (phone.frame(of: ref) != nil)
    }

    /// Settled once for a frame, however many of the cards moved in it, and not while the page only scrolls.
    private func recount() {
        guard isStale else { return }
        isStale = false
        let document = workspace.editor.document, picked = workspace.editor.selection
        let now = picked.flatMap { ref in document.block(ref).map { SiteOnPage(ref, $0, of: document, on: phone) } }
        // With no row to draw it from, not even the person changing it sees it.
        guest = phone.places.held.map(isDrawn) == true ? now?.guest(workspace.editor.item) : nil
        // The settings say how many there are, and why the others aren't: told again when a card comes or goes.
        if counted.block == picked, counted.cards != now?.count { DispatchQueue.main.async { [weak self] in self?.workspace.objectWillChange.send() } }
        counted = (picked, now?.count)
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
        phone.places.hold(nil)
        watching = []
        scrolls = []
        hearing = nil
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
        if let runtime = phone.places.runtime, runtime !== heard {
            heard = runtime
            hearing = runtime.queriesDidChange.sink { [weak self] _ in self?.tellOfChange() }
        }
        tellOfChange()
        if block == awaited { DispatchQueue.main.async { [weak self] in self?.bringIntoView() } }
        // What is on the phone only while it is changed has come: the settings can say what it says.
        if awaitsGuest, block == workspace.editor.selection, let held = phone.places.held, isDrawn(held) {
            awaitsGuest = false
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                workspace.look(on: phone)
                awaited = workspace.editor.selection
                bringIntoView()
            }
        }
        if block == workspace.editor.selection { isStale = true }
        if block == workspace.editor.selection || block == hover?.ref { redraw() }
    }

    private func tellOfChange() { if workspace.active === phone { workspace.pageDidChange.send() } }

    /// Drawn in the next layout, by when a page being scrolled has moved everything it moves.
    private func redraw() { setNeedsLayout() }

    override func layoutSubviews() {
        super.layoutSubviews()
        recount()
        invitation.isHidden = !editsBlocks || !workspace.editor.document.isEmpty(phone.pageId)
        invitation.center = CGPoint(x: bounds.midX, y: bounds.midY)
        let picked = editsBlocks ? workspace.editor.selection.map { Spot(ref: $0, part: workspace.editor.item?.part) } : nil
        let other = hover == picked ? nil : hover
        show(selected, around: picked)
        show(hovered, around: other)
        showAlike(picked)
        follow([picked, other].compactMap { $0?.ref })
    }

    /// A design is no one card's. All that it draws are outlined, and one of them stands for the rest.
    private func showAlike(_ spot: Spot?) {
        let others = spot.flatMap { spot -> [CGRect]? in
            guard let item = SiteItem(spot.part, in: workspace.editor.document.block(spot.ref)), item.query != nil else { return nil }
            return Array(phone.frames(of: spot.ref, item: item.part.item, kind: item.part.kind).dropFirst())
        } ?? []
        while alike.count < others.count {
            let outline = Outline()
            outline.isFaint = true
            alike.append(outline)
            insertSubview(outline, belowSubview: selected)
        }
        for (index, outline) in alike.enumerated() { outline.show(others.indices.contains(index) ? others[index] : nil, titled: nil, in: bounds) }
    }

    private func show(_ outline: Outline, around spot: Spot?) {
        let block = spot.flatMap { workspace.editor.document.block($0.ref) }, item = SiteItem(spot?.part, in: block)
        // One that is there only while it is changed is no part of the page.
        let guest = outline === selected ? guest : nil
        outline.isDashed = guest != nil
        outline.show(spot.flatMap(frame), titled: spot.map { spot in
            let title = item.map { workspace.title(of: $0, in: spot.ref) } ?? workspace.title(of: spot.ref)
            return guest.map { "\(title) · only \($0 == .look ? "like this" : "here") while you change it" } ?? title
        }, in: bounds, atFoot: spot.map { $0.ref.form != nil && $0.part == nil } ?? false)
    }

    /// A card says where it is. Any other thing in a block is where its words were seen, and moves with the block.
    private func frame(of spot: Spot) -> CGRect? {
        if spot.ref.form != nil {
            // What is in a box or a sum is where its words were seen.
            if let part = spot.part, part.mark == nil, let seen = workspace.seen, seen.block == spot.ref, seen.part == part, let own = seen.frame, !own.isNull, let home = phone.frame(of: spot.ref) { return own.offsetBy(dx: home.minX, dy: home.minY) }
            return workspace.editor.document.block(spot.ref).flatMap { phone.frame(of: spot.ref, spot.part, in: $0) }
        }
        if let part = spot.part, let item = part.item {
            // A design that no card has on now is the list's.
            if let kind = part.kind { return phone.frames(of: spot.ref, item: item, kind: kind).first ?? phone.frame(of: spot.ref) }
            if let own = phone.frame(of: spot.ref, item: item) { return own }
        }
        guard let block = uncovered(spot.ref) else { return spot.ref.blockId == CmsMasthead.pageBlockId ? phone.barFrame : nil }
        guard let part = spot.part, let seen = workspace.seen, seen.block == spot.ref, seen.part == part, let own = seen.frame, !own.isNull else { return block }
        return own.offsetBy(dx: block.minX, dy: block.minY)
    }

    /// Where a block is seen. A header runs on under the first card, which stands over its foot: a line round all of it went
    /// through the card's words.
    private func uncovered(_ ref: SiteBlockRef) -> CGRect? {
        guard let whole = phone.frame(of: ref) else { return nil }
        var after: [SiteBlockRef] = []
        workspace.editor.document.walk(ref.pageId) { place, blocks in
            let ids = blocks.compactMap { $0.objectValue?.string("id") }
            if ref.blockId == CmsMasthead.pageBlockId { after = ids.map { SiteBlockRef(pageId: place.pageId, blockId: $0) }; return false }
            guard let index = ids.firstIndex(of: ref.blockId) else { return true }
            after = ids[(index + 1)...].prefix(3).map { SiteBlockRef(pageId: place.pageId, blockId: $0) }
            return false
        }
        let tops = after.compactMap { phone.frame(of: $0) }.filter { $0.minY > whole.minY + 12 && $0.minY < whole.maxY && $0.maxX > whole.minX && $0.minX < whole.maxX }.map(\.minY)
        return tops.min().map { CGRect(x: whole.minX, y: whole.minY, width: whole.width, height: $0 - whole.minY - 2) } ?? whole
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

    /// The marker that moves with it. The whole of a form stays where it is while what is on it is scrolled.
    private func key(of block: SiteBlockRef) -> CmsBlockPlaces.Key {
        guard let form = block.form else { return .init(pageId: block.pageId, blockId: block.blockId) }
        let part = block == workspace.editor.selection ? workspace.editor.item?.part.marked : nil, mark = part?.mark
        let own = CmsBlockPlaces.key(ofForm: form, item: mark?.index, list: mark?.list)
        guard mark?.list != "inputs", !phone.places.isDrawn(own) || mark == nil, let json = workspace.editor.document.block(block) else { return own }
        // A section goes by the first box in it that is there.
        let boxes = SiteForm.parts(of: json, asks: phone.form?.asks, showing: part?.path).first { $0.path == part?.path ?? ["props"] }?.boxes.sorted() ?? []
        return boxes.lazy.map { CmsBlockPlaces.key(ofForm: form, item: $0, list: "inputs") }.first(where: self.phone.places.isDrawn) ?? own
    }

    /// The scroll views around a block, innermost first, no further out than the phone: an iPhone's
    /// desk scrolls too. A CMS page's own stands beside its sections, not over them.
    private func scrollViews(around block: SiteBlockRef) -> [UIScrollView] {
        var out: [UIScrollView] = [], view = phone.places.view(of: key(of: block))
        while let here = view, here !== phone.glass {
            if let scroll = here as? UIScrollView ?? (here as? RipulAssociatedScrollViewHost)?.ripulAssociatedScrollView, !out.contains(scroll) { out.append(scroll) }
            view = here.superview
        }
        return out
    }

    // MARK: - Touches

    /// The bars keep their taps, so moving between pages works while editing, and so does the way out of a form.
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
        return phone.block(at: recognizer.location(in: self)).map { $0.form == nil } ?? false
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        workspace.activeID = phone.id
        workspace.touched = tap.location(in: self)
        workspace.tool?.tapped(tap.location(in: self), on: phone, in: workspace)
    }

    @objc private func hovering(_ gesture: UIHoverGestureRecognizer) {
        let point = gesture.state == .ended || gesture.state == .cancelled ? nil : gesture.location(in: self)
        guard editsBlocks else { workspace.tool?.hovered(point, on: phone, in: workspace); return }
        let next = point.flatMap(phone.item).map { found in Spot(ref: found.block, part: found.item.map(SitePart.init).map { found.block.form == nil ? $0 : workspace.part(tapped: $0, in: found.block) }) }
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
        // What is on a form is moved in its outline.
        guard let host = superview, let block = phone.block(at: start), block.form == nil, let frame = phone.frame(of: block) else { return }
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

    /// Round what isn't on the page for anybody else.
    var isDashed = false
    private let dashes = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isHidden = true
        layer.borderWidth = 2
        dashes.fillColor = nil
        dashes.lineWidth = 2
        dashes.lineDashPattern = [6, 4]
        layer.addSublayer(dashes)
        layer.cornerCurve = .continuous
        layer.cornerRadius = 6
        pill.layer.cornerRadius = 4
        tag_.font = .ripul(.caption2)
        tag_.textColor = .white // theme-exempt: words on the accent, as a selection's tag is everywhere
        pill.addSubview(tag_)
        addSubview(pill)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    /// `atFoot`: its name goes inside at the foot, where what is over its top isn't in the way.
    func show(_ block: CGRect?, titled title: String?, in screen: CGRect, atFoot: Bool = false) {
        guard let block, block.intersects(screen) else { isHidden = true; return }
        isHidden = false
        frame = block.insetBy(dx: -2, dy: -2)
        layer.borderColor = isDashed ? UIColor.clear.cgColor : UIColor.ripul(.accent).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dashes.isHidden = !isDashed
        dashes.strokeColor = UIColor.ripul(.accent).cgColor
        dashes.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerRadius: 5).cgPath
        CATransaction.commit()
        pill.backgroundColor = .ripul(.accent)
        pill.isHidden = title?.isEmpty ?? true
        tag_.text = title
        // What it says of one that isn't there for anybody else is worth the room.
        let most = max(40, isDashed ? screen.width - 24 : min(220, screen.width - 24)), size = tag_.sizeThatFits(CGSize(width: most, height: 20))
        let width = min(size.width, most) + 10, height = size.height + 4
        let above = !atFoot && block.minY - height - 6 > 48
        // At the top of a phone the corner is round, and the page's own name and Back are there. Its foot is free.
        let isAtFoot = atFoot || !above && block.minY < 40 && block.height > 70 && block.maxY < screen.maxY - 40
        pill.frame = CGRect(x: max(0, -frame.minX + (isAtFoot ? 8 : 4)), y: above ? -height - 2 : isAtFoot ? bounds.height - height - 6 : 4, width: width, height: height)
        tag_.frame = CGRect(x: 5, y: 2, width: width - 10, height: size.height)
    }
}
#endif
