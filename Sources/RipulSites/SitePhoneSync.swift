#if os(iOS)
import Combine
import UIKit
import RipulAgentCore
import RipulCmsUI

/// Several phones driven together: what is done on the one under the finger is done on the others.
///
/// They follow what was meant and not where the finger was, because a button stands somewhere else on every size of phone.
/// Where somebody is in the app, what they have chosen, how far down they are and what they type is told from one app to the
/// others. Any other tap is made on the same thing there (`ScreenTwin`).
///
/// **Only the phone under the finger changes anything.** They are all the same person: a shift saved on three phones would be
/// saved three times. The others wait for the answer the first one gets, and go on as it does.
@MainActor
final class SitePhoneSync {
    private unowned let workspace: SiteWorkspace
    /// The phone touched last.
    private(set) weak var leader: SitePhone?
    private weak var leading: CmsRuntime?
    private var following: [AnyCancellable] = []
    private var watching: [AnyCancellable] = []
    private var listeners: [SitePhone.ID: Listener] = [:]
    #if targetEnvironment(macCatalyst)
    private var scrollListeners: [SitePhone.ID: ScrollListener] = [:]
    #endif
    /// What the finger is on that moves.
    private var moving: [Moving] = []
    private var isTouched = false, stillFor = 0
    private var frames: CADisplayLink?
    private var answers = Answers()
    /// Phones whose app is not there yet.
    private var arriving: [SitePhone.ID: AnyCancellable] = [:]

    /// On Mac Catalyst each phone's `glass` is its own `UIWindow`, whose `.window` is nil.
    private static func isLive(_ glass: UIView?) -> Bool {
        guard let glass else { return false }
        if let window = glass as? UIWindow { return !window.isHidden && window.windowScene != nil }
        return glass.window != nil
    }

    private var others: [SitePhone] { workspace.phones.filter { $0 !== leader && !$0.isFloating && Self.isLive($0.glass) } }

    init(_ workspace: SiteWorkspace) {
        self.workspace = workspace
        SitePhoneSync.current = self
        PresentingGate.install()
        workspace.objectWillChange.debounce(for: .milliseconds(60), scheduler: RunLoop.main).sink { [weak self] _ in self?.wire() }.store(in: &watching)
        for name in [UITextField.textDidChangeNotification, UITextView.textDidChangeNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] in self?.typed(in: $0.object as? UIView) }.store(in: &watching) // perf-ok: only while phones are driven together
        }
        wire()
        if let phone = workspace.active { lead(phone) }
        catchUp()
    }

    func end() {
        listeners.values.forEach { $0.view?.removeGestureRecognizer($0) }
        listeners = [:]
        #if targetEnvironment(macCatalyst)
        scrollListeners.values.forEach { $0.view?.removeGestureRecognizer($0) }
        scrollListeners = [:]
        #endif
        (following, watching, moving, arriving) = ([], [], [], [:])
        frames?.invalidate()
        frames = nil
        for phone in workspace.phones { phone.places.runtime?.mutationExecutor = nil }
        if SitePhoneSync.current === self { SitePhoneSync.current = nil }
    }

    /// Phones come and go, and each starts afresh as somebody signs in or out.
    func wire() {
        for phone in workspace.phones {
            if phone.places.runtime == nil, arriving[phone.id] == nil {
                arriving[phone.id] = phone.controller.placeChanged.first().receive(on: RunLoop.main).sink { [weak self, weak phone] _ in
                    guard let self, let phone else { return }
                    arriving[phone.id] = nil
                    wire()
                    if phone !== leader { bring(phone) }
                }
            }
            if let glass = phone.glass, listeners[phone.id]?.view !== glass {
                listeners[phone.id].map { $0.view?.removeGestureRecognizer($0) }
                let listener = Listener { [weak self, weak phone] in if let phone { self?.heard($0, on: phone) } }
                glass.addGestureRecognizer(listener)
                listeners[phone.id] = listener
            }
            #if targetEnvironment(macCatalyst)
            if let glass = phone.glass, scrollListeners[phone.id]?.view !== glass {
                scrollListeners[phone.id].map { $0.view?.removeGestureRecognizer($0) }
                let scroller = ScrollListener { [weak self, weak phone] in if let phone { self?.heard($0, on: phone) } }
                glass.addGestureRecognizer(scroller)
                scrollListeners[phone.id] = scroller
            }
            #endif
            if let runtime = phone.places.runtime, runtime.mutationExecutor == nil {
                runtime.mutationExecutor = { [weak self, weak runtime] slug, params in
                    guard let runtime else { throw CancellationError() }
                    guard let self, SitePhoneSync.current === self else { return try await runtime.change(slug, params) }
                    return try await answers.answer(to: slug, isAsked: runtime === leader?.places.runtime) { try await runtime.change(slug, params) }
                }
            }
        }
        listeners = listeners.filter { id, _ in workspace.phones.contains { $0.id == id } }
        #if targetEnvironment(macCatalyst)
        scrollListeners = scrollListeners.filter { id, _ in workspace.phones.contains { $0.id == id } }
        #endif
        arriving = arriving.filter { id, _ in workspace.phones.contains { $0.id == id } }
        if let leader, leader.places.runtime !== leading { follow(leader) } else if leader == nil, let phone = workspace.active { lead(phone) }
    }

    // MARK: - Who leads

    private func lead(_ phone: SitePhone) {
        guard phone !== leader || phone.places.runtime !== leading else { return }
        follow(phone)
    }

    private func follow(_ phone: SitePhone) {
        (leader, leading) = (phone, phone.places.runtime)
        moving = []
        following = [phone.controller.placeChanged.sink { [weak self] place in self?.others.forEach { $0.controller.go(to: place) } }]
        guard let runtime = phone.places.runtime else { return }
        following.append(runtime.chosen.debounce(for: .milliseconds(60), scheduler: RunLoop.main).sink { [weak self, weak runtime] in
            guard let self, let runtime else { return }
            let choices = runtime.choices
            others.forEach { $0.places.runtime?.choose(choices) }
        })
        following.append(runtime.outOfDate.sink { [weak self] query in self?.others.forEach { $0.places.runtime?.readAgain(query) } })
        // Put away by a tap beside it, or at its own time. Theirs have had as long to go by themselves.
        following.append(phone.layer.$covers.map(\.isEmpty).removeDuplicates().dropFirst().debounce(for: .milliseconds(500), scheduler: RunLoop.main).sink { [weak self] isEmpty in
            if isEmpty { self?.others.forEach { $0.layer.closeAll() } }
        })
    }

    /// Everybody where the leader is.
    private func catchUp() {
        others.forEach(bring)
        // Its page has to be there first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, let page = leader?.glass.flatMap(Self.pageScroll) else { return }
            follow(Moving(page, isPage: true))
        }
    }

    private func bring(_ phone: SitePhone) {
        guard let leader else { return }
        if let place = leader.controller.place { phone.controller.go(to: place) }
        if let choices = leader.places.runtime?.choices { phone.places.runtime?.choose(choices) }
    }

    // MARK: - What the finger does

    private func heard(_ touch: Listener.Heard, on phone: SitePhone) {
        lead(phone)
        guard let glass = phone.glass else { return }
        switch touch {
        case .down(let point): isTouched = true; watchScrolls(under: point, on: glass)
        case .tap(let point): tapped(point, on: phone, glass)
        case .up: isTouched = false
        }
    }

    private func tapped(_ point: CGPoint, on phone: SitePhone, _ glass: UIView) {
        // With a tool in hand a tap picks a block, on the one phone.
        guard workspace.tool == nil, let (thing, place) = ScreenTwin.under(point, on: glass), !thing.isField else { return }
        let before = phone.controller.place, block = Self.block(at: point, on: phone, glass)
        let within = block.flatMap { phone.places.frame(of: $0, in: glass) }.map { CGPoint(x: (point.x - $0.minX) / max(1, $0.width), y: (point.y - $0.minY) / max(1, $0.height)) }
        let opened = PresentingGate.count
        Task { [weak self] in
            // Going to a page is told by itself, and what opens over the whole screen opens once.
            try? await Task.sleep(for: .milliseconds(110))
            guard let self, leader === phone, phone.controller.place == before, PresentingGate.count == opened else { return }
            for other in others {
                guard let screen = other.glass else { continue }
                // In the same block, as far into it. Without one it is in the bars: as far across the phone.
                let there = block.flatMap { other.places.frame(of: $0, in: screen) }
                let spot = zip(there, within).map { CGPoint(x: $0.minX + $1.x * $0.width, y: $0.minY + $1.y * $0.height) }
                    ?? CGPoint(x: point.x / max(1, glass.bounds.width) * screen.bounds.width, y: point.y)
                thing.twin(at: spot, place: place, on: screen)?.press()
            }
            // Whatever a press did differently there is put right.
            try? await Task.sleep(for: .milliseconds(500))
            guard leader === phone else { return }
            others.forEach(bring)
        }
    }

    // MARK: - How far down

    /// Something a finger moves, where it was at the last frame, and the same thing on the others.
    private final class Moving {
        let scroll: UIScrollView
        /// The page itself, and not something on it.
        let isPage: Bool
        let isDown: Bool
        var at: CGPoint
        var twins: [SitePhone.ID: UIScrollView] = [:]

        init(_ scroll: UIScrollView, isPage: Bool) {
            (self.scroll, self.isPage, at) = (scroll, isPage, scroll.contentOffset)
            isDown = isPage || scroll.contentSize.height - scroll.bounds.height > scroll.contentSize.width - scroll.bounds.width
        }
    }

    /// Every one the finger is on. Found by where they are: a page's own is beside what it scrolls, and not around it. Where
    /// each has got to is looked at every frame, until all is still: a page tells nobody that it moves.
    private func watchScrolls(under point: CGPoint, on glass: UIView) {
        let page = Self.pageScroll(on: glass)
        moving = Self.scrolls(on: glass).filter { $0.convert($0.bounds, to: glass).contains(point) }.map { Moving($0, isPage: $0 === page) }
        stillFor = 0
        guard frames == nil, !moving.isEmpty else { return }
        frames = CADisplayLink(target: Frame { [weak self] in self?.look() }, selector: #selector(Frame.came)) // perf-ok: only while a finger is on phones driven together, and until what it set going has come to rest
        frames?.add(to: .main, forMode: .common)
    }

    private func look() {
        var hasMoved = false
        for one in moving where one.scroll.contentOffset != one.at {
            one.at = one.scroll.contentOffset
            hasMoved = true
            follow(one)
        }
        stillFor = hasMoved || isTouched ? 0 : stillFor + 1
        if stillFor == 3 { for one in moving where one.isPage { ([one.scroll] + one.twins.values).forEach(ScreenTwin.tellPlaces) } }
        guard stillFor > 40 else { return }
        frames?.invalidate()
        frames = nil
    }

    private final class Frame: NSObject {
        private let look: () -> Void
        init(_ look: @escaping () -> Void) { self.look = look }
        @objc func came() { look() }
    }

    private func follow(_ one: Moving) {
        guard let leader, let glass = leader.glass else { return }
        let (least, most) = Self.ends(of: one.scroll, one.isDown), at = one.isDown ? one.scroll.contentOffset.y : one.scroll.contentOffset.x
        let far = most > least ? min(1, max(0, (at - least) / (most - least))) : 0
        let head = one.isPage ? head(of: one.scroll, on: leader, glass) : nil
        // The last of the way brings each to its own end, where a page's own button may be.
        let left = min(1, max(0, (most - at) / max(1, one.scroll.bounds.height * 0.4)))
        for other in others {
            guard let screen = other.glass else { continue }
            if one.twins[other.id]?.window == nil { one.twins[other.id] = twin(of: one, from: leader, glass, on: other, screen) }
            guard let twin = one.twins[other.id] else { continue }
            let (least, most) = Self.ends(of: twin, one.isDown)
            var to = least + (most - least) * far
            if let head, let there = other.places.frame(of: head.block, in: screen) {
                let into = head.line - head.frame.minY, same = there.minY + (into > 0 ? into / head.frame.height * there.height : into)
                to = min(most, max(least, (twin.contentOffset.y + same - Self.line(of: twin, on: screen)) * left + most * (1 - left)))
            }
            let offset = one.isDown ? CGPoint(x: twin.contentOffset.x, y: to) : CGPoint(x: to, y: twin.contentOffset.y)
            if abs(offset.x - twin.contentOffset.x) > 0.5 || abs(offset.y - twin.contentOffset.y) > 0.5 { twin.setContentOffset(offset, animated: false) }
        }
    }

    /// The block at the top of a page, just under its bars. The others have it there too: the same page is longer on a
    /// narrow phone, and by how far along it alone they were some rows apart.
    private func head(of scroll: UIScrollView, on phone: SitePhone, _ glass: UIView) -> (block: CmsBlockPlaces.Key, frame: CGRect, line: CGFloat)? {
        let line = Self.line(of: scroll, on: glass)
        var best: (block: CmsBlockPlaces.Key, frame: CGRect, line: CGFloat)?
        // Between two blocks it is the next, and not what holds them both.
        for below in stride(from: CGFloat(1), through: 33, by: 8) {
            guard let block = Self.block(at: CGPoint(x: glass.bounds.midX, y: line + below), on: phone, glass), let frame = phone.places.frame(of: block, in: glass), frame.height > 0 else { continue }
            if best.map({ frame.height < $0.frame.height }) ?? true { best = (block, frame, line) }
            if frame.height < glass.bounds.height / 2 { break }
        }
        return best
    }

    /// Where a page's top is on a phone, under its bars.
    private static func line(of scroll: UIScrollView, on glass: UIView) -> CGFloat { scroll.convert(scroll.bounds, to: glass).minY + scroll.adjustedContentInset.top }

    /// The whole of a block, whichever of its cards is there.
    private static func block(at point: CGPoint, on phone: SitePhone, _ glass: UIView) -> CmsBlockPlaces.Key? {
        // The whole of a form stays where it is as what is on it scrolls: one of its boxes tells how far.
        phone.places.block(at: point, in: glass).flatMap { CmsBlockPlaces.form(ofBlock: $0.blockId) == nil ? .init(pageId: $0.pageId, blockId: $0.blockId) : $0.item == nil ? nil : $0 }
    }

    private static func ends(of scroll: UIScrollView, _ isDown: Bool) -> (CGFloat, CGFloat) {
        let inset = scroll.adjustedContentInset
        let least = isDown ? -inset.top : -inset.left
        return (least, max(least, isDown ? scroll.contentSize.height + inset.bottom - scroll.bounds.height : scroll.contentSize.width + inset.right - scroll.bounds.width))
    }

    /// The page's own, or the one in the same block.
    private func twin(of one: Moving, from phone: SitePhone, _ glass: UIView, on other: SitePhone, _ screen: UIView) -> UIScrollView? {
        if one.isPage { return Self.pageScroll(on: screen) }
        let frame = one.scroll.convert(one.scroll.bounds, to: glass)
        guard let block = Self.block(at: CGPoint(x: frame.midX, y: frame.midY), on: phone, glass), let there = other.places.frame(of: block, in: screen) else { return nil }
        return Self.scrolls(on: screen).first { twin in
            let frame = twin.convert(twin.bounds, to: screen)
            return there.insetBy(dx: -2, dy: -2).contains(CGPoint(x: frame.midX, y: frame.midY)) && (twin.contentSize.width > twin.bounds.width + 1) == !one.isDown
        }
    }

    /// Down the whole page, of those on show the one with most in it.
    private static func pageScroll(on glass: UIView) -> UIScrollView? {
        scrolls(on: glass).filter { $0.bounds.width > glass.bounds.width * 0.6 && $0.contentSize.height > $0.bounds.height && $0.frame.height > glass.bounds.height * 0.5 }.max { $0.contentSize.height < $1.contentSize.height }
    }

    private static func scrolls(on glass: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        func look(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let scroll = view as? UIScrollView { found.append(scroll) }
            view.subviews.forEach(look)
        }
        look(glass)
        return found.filter { $0.convert($0.bounds, to: glass).intersects(glass.bounds) }
    }

    // MARK: - Words

    private var isTyping = false

    private func typed(in view: UIView?) {
        guard !isTyping, let view, let glass = leader?.glass, view.isDescendant(of: glass), let place = Self.fields(on: glass).firstIndex(where: { $0 === view }) else { return }
        // Setting the words there says so in the same way.
        isTyping = true
        defer { isTyping = false }
        for other in others {
            guard let screen = other.glass else { continue }
            let fields = Self.fields(on: screen)
            guard fields.indices.contains(place) else { continue }
            switch (view, fields[place]) {
            case let (from as UITextField, to as UITextField) where to.text != from.text:
                to.text = from.text
                to.sendActions(for: .editingChanged)
            case let (from as UITextView, to as UITextView) where to.text != from.text:
                to.text = from.text
                to.delegate?.textViewDidChange?(to)
            default: break
            }
        }
    }

    private static func fields(on glass: UIView) -> [UIView] {
        var found: [UIView] = []
        func look(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if view is UITextField || view is UITextView { found.append(view) }
            view.subviews.forEach(look)
        }
        look(glass)
        return found
    }

    // MARK: - Following

    static weak var current: SitePhoneSync?

    /// A phone that does as another does opens nothing over the real screen, and calls nobody.
    static func isFollowing(_ phone: SitePhone) -> Bool { current.map { $0.leader !== phone && $0.workspace.phones.contains { $0 === phone } } ?? false }

    /// The one a view is on, if that one is following.
    fileprivate static func follower(holding view: UIView?) -> SitePhone? {
        guard let view, let current else { return nil }
        return current.others.first { phone in phone.glass.map { view.isDescendant(of: $0) } ?? false }
    }
}

private func zip<A, B>(_ a: A?, _ b: B?) -> (A, B)? { if let a, let b { (a, b) } else { nil } }

/// The answers a change got, for the phones that asked for the same and are to have the same.
@MainActor
private final class Answers {
    typealias Answer = Result<CmsClient.MutationRunResult, Error>
    private var kept: [String: (at: Date, task: Task<CmsClient.MutationRunResult, Error>)] = [:]

    func answer(to slug: String, isAsked: Bool, _ ask: @escaping @MainActor () async throws -> CmsClient.MutationRunResult) async throws -> CmsClient.MutationRunResult {
        if isAsked {
            let task = Task { try await ask() }
            kept[slug] = (Date(), task)
            return try await task.value
        }
        // The one that leads may ask a moment later.
        for _ in 0..<20 {
            if let answer = kept[slug], answer.at.timeIntervalSinceNow > -20 { return try await answer.task.value }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw CancellationError()
    }
}

/// Hears where a finger came down and whether it was a tap, and takes nothing from anybody.
private final class Listener: UIGestureRecognizer, UIGestureRecognizerDelegate {
    enum Heard { case down(CGPoint), tap(CGPoint), up }
    private let hears: (Heard) -> Void
    private var start: (point: CGPoint, time: TimeInterval)?

    init(hears: @escaping (Heard) -> Void) {
        self.hears = hears
        super.init(target: nil, action: nil)
        (cancelsTouchesInView, delaysTouchesBegan, delaysTouchesEnded) = (false, false, false)
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first, start == nil, numberOfTouches <= 1 else { start = nil; return }
        let point = touch.location(in: view)
        start = (point, touch.timestamp)
        hears(.down(point))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let start, let touch = touches.first else { return }
        let point = touch.location(in: view)
        if hypot(point.x - start.point.x, point.y - start.point.y) > 14 { self.start = nil }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        hears(.up)
        if let start, let touch = touches.first, touch.timestamp - start.time < 0.7 { hears(.tap(start.point)) }
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        hears(.up)
        state = .failed
    }
    override func reset() { start = nil }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    func gestureRecognizer(_ one: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

#if targetEnvironment(macCatalyst)
/// Hears two-finger trackpad and mouse-wheel scrolling over a phone window on Mac Catalyst,
/// where scroll events bypass `touchesBegan` and wouldn't otherwise start `watchScrolls`.
private final class ScrollListener: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    private let hears: (Listener.Heard) -> Void

    init(hears: @escaping (Listener.Heard) -> Void) {
        self.hears = hears
        super.init(target: nil, action: nil)
        allowedTouchTypes = []
        allowedScrollTypesMask = .all
        (cancelsTouchesInView, delaysTouchesBegan, delaysTouchesEnded) = (false, false, false)
        delegate = self
        addTarget(self, action: #selector(scrolled))
    }

    @objc private func scrolled() {
        switch state {
        case .began: hears(.down(location(in: view)))
        case .ended, .cancelled, .failed: hears(.up)
        default: break
        }
    }

    func gestureRecognizer(_ one: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
#endif

/// What opens over a page opens over the real screen, where there is room for one. A phone that follows has it closed again
/// before it is seen, and its app is told so.
@MainActor
private enum PresentingGate {
    /// How many have been opened, by any phone or by the app around them.
    static var count = 0
    private static var isIn = false

    static func install() {
        guard !isIn else { return }
        isIn = true
        guard let from = class_getInstanceMethod(UIViewController.self, #selector(UIViewController.present(_:animated:completion:))),
              let to = class_getInstanceMethod(UIViewController.self, #selector(UIViewController.sitePhonePresent(_:animated:completion:))) else { return }
        method_exchangeImplementations(from, to)
    }
}

private extension UIViewController {
    @objc func sitePhonePresent(_ opened: UIViewController, animated: Bool, completion: (() -> Void)?) {
        guard SitePhoneSync.follower(holding: viewIfLoaded) != nil else {
            PresentingGate.count += 1
            return sitePhonePresent(opened, animated: animated, completion: completion)
        }
        completion?()
        // As if somebody had pulled it down: what opened it is told that it has gone.
        DispatchQueue.main.async { if let sheet = opened.presentationController { sheet.delegate?.presentationControllerDidDismiss?(sheet) } }
    }
}
#endif
