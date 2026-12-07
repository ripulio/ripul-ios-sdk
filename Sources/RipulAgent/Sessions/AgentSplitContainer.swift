#if os(iOS)
import SwiftUI
import UIKit

/// The Agents screen's list and chat as two child controllers of one UIKit container
/// (`NativeChatPerformance.agentSplitContainer`; `docs/plans/agents-split-container.md`,
/// Step 1a). In place of `SessionChatColumns`' SwiftUI stack: side by side at 800 pt and wider,
/// and narrower the chat over the list, the list hidden (`isHidden`, never out of the window)
/// while the chat covers it.
///
/// Stage 1: layout and visibility. The chat moves by its layer, following the screen's
/// `chatOffset` for an open, a back tap and a landing (each one animation on the layer).
/// Stage 2: a finger's swipe back moves the layer directly (`AgentSplitSlideDriver`), with no
/// SwiftUI render per frame, and springs it home or to the edge on release. Later stages set
/// the roots once and add the lazy panels.
struct AgentSplitContainer: UIViewControllerRepresentable {
    let width: CGFloat
    let showsBoth: Bool
    let showingList: Bool
    let chatOffset: CGFloat
    let canInteractWithChat: Bool
    let hasActiveChat: Bool
    let listWidth: CGFloat
    let list: AnyView
    let chat: AnyView
    /// The screen's handle on a finger's slide (stage 2), when it has one.
    var slideDriver: AgentSplitSlideDriver?

    func makeUIViewController(context: Context) -> AgentSplitContainerController {
        let controller = AgentSplitContainerController(list: list, chat: chat)
        slideDriver?.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: AgentSplitContainerController, context: Context) {
        controller.setContent(list: list, chat: chat)
        let state = AgentSplitContainerController.State(
            width: width, showsBoth: showsBoth, showingList: showingList, chatOffset: chatOffset,
            canInteractWithChat: canInteractWithChat, hasActiveChat: hasActiveChat, listWidth: listWidth)
        // A navigation SwiftUI animates (an open, a landing) moves the chat's layer on the same
        // curve; a swipe's frames come without one and are applied as they come.
        if context.transaction.animation != nil, !context.transaction.disablesAnimations {
            if #available(iOS 18.0, *) {
                context.animate(changes: { controller.apply(state, animated: true) },
                                // One run-loop turn after the slide has come to rest, as the
                                // chat's own layer does: nothing hides mid-commit.
                                completion: { DispatchQueue.main.async { controller.settle() } })
                return
            }
        }
        controller.apply(state, animated: false)
        controller.settle()
    }
}

@MainActor
final class AgentSplitContainerController: UIViewController {
    struct State: Equatable {
        var width: CGFloat = 0
        var showsBoth = false
        var showingList = true
        var chatOffset: CGFloat = 0
        var canInteractWithChat = true
        var hasActiveChat = false
        var listWidth: CGFloat = 0
    }

    private let listHost: TimedHostingController
    private let chatHost: TimedHostingController
    private let separator = UIView()
    private var state = State()
    private var isAppeared = false
    /// Where a finger (or its release's spring) has the chat; while set, the screen's
    /// `chatOffset` doesn't move the chat, so a render mid-swipe can't snap it home.
    private(set) var liveOffset: CGFloat?
    private var liveAnimator: UIViewPropertyAnimator?
    /// Told how far the chat is carried, for views that place themselves by the window.
    var displacement: SlideDisplacement?

    init(list: AnyView, chat: AnyView) {
        listHost = TimedHostingController(rootView: list)
        chatHost = TimedHostingController(rootView: chat)
        super.init(nibName: nil, bundle: nil)
        // Named in `[HOSTTIME]`, so stage 3 can see what each new root costs.
        listHost.timerName = "splitList"
        chatHost.timerName = "splitChat"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Children see appear and disappear only when they're really on screen: UIKit would send
    /// them to hidden children too, and flipping `isHidden` sends nothing.
    override var shouldAutomaticallyForwardAppearanceMethods: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.clipsToBounds = true
        // The list is placed below the bar by the screen; its own safe area would add the
        // window's top inset again (`DetachableHost`, about 85 pt twice on the Duo).
        listHost.safeAreaRegions = []
        // Messages run under the top and bottom glass; the composer handles the keyboard.
        chatHost.safeAreaRegions = .container
        for host in [listHost, chatHost] {
            host.view.backgroundColor = .clear
            addChild(host)
            view.addSubview(host.view)
            host.didMove(toParent: self)
        }
        separator.backgroundColor = UIColor.ripul(.separator)
        separator.isUserInteractionEnabled = false
        view.addSubview(separator)
    }

    func setContent(list: AnyView, chat: AnyView) {
        // Stage 1 takes new roots as `SessionChatColumns` gave them; stage 3 sets them once.
        #if DEBUG
        MainThreadSampler.count("split.reroot")
        #endif
        listHost.rootView = list
        chatHost.rootView = chat
    }

    /// Where the chat rests and how far it is from there.
    func apply(_ new: State, animated: Bool) {
        let layoutChanged = new.width != state.width || new.showsBoth != state.showsBoth
            || new.listWidth != state.listWidth
        state = new
        if layoutChanged { view.setNeedsLayout(); view.layoutIfNeeded() }
        // The list shows the moment anything uncovers it; it's hidden again only once the chat
        // rests over it (`settle`).
        if listCanShow { setListHidden(false) }
        chatHost.view.isHidden = !state.showsBoth && !state.hasActiveChat
        if liveOffset == nil || state.showsBoth {
            chatHost.view.layer.setAffineTransform(state.showsBoth ? .identity
                : CGAffineTransform(translationX: state.chatOffset, y: 0))
        }
        listHost.view.isUserInteractionEnabled = state.showsBoth || state.showingList
        chatHost.view.isUserInteractionEnabled = (state.showsBoth || !state.showingList) && state.canInteractWithChat
        listHost.view.accessibilityElementsHidden = !state.showsBoth && !state.showingList
        chatHost.view.accessibilityElementsHidden = !state.showsBoth && state.showingList
        view.accessibilityElements = state.showsBoth ? [listHost.view!, chatHost.view!] : nil
    }

    /// After a move has come to rest: a chat resting over the list hides it.
    func settle() {
        if !listCanShow { setListHidden(true) }
    }

    /// The list can be seen: two columns, the list showing, or the chat moved off it.
    private var listCanShow: Bool {
        state.showsBoth || state.showingList || !state.hasActiveChat || state.chatOffset > 0.5
            || (liveOffset ?? 0) > 0.5
    }

    // MARK: Stage 2: a finger's slide

    /// The chat follows the finger: its layer only, no SwiftUI. The list is shown first.
    func track(_ offset: CGFloat) {
        guard !state.showsBoth else { return }
        liveAnimator?.stopAnimation(true)
        liveAnimator = nil
        let offset = max(0, offset)
        liveOffset = offset
        if offset > 0.5 { setListHidden(false) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chatHost.view.layer.setAffineTransform(CGAffineTransform(translationX: offset, y: 0))
        CATransaction.commit()
        displacement?.carried = offset
    }

    /// Springs the chat from where the finger left it to `target` (the edge, or home at 0)
    /// with the finger's speed, then hands back to the screen one turn later.
    func finish(to target: CGFloat, velocity: CGFloat, completion: @escaping () -> Void) {
        guard let from = liveOffset, !state.showsBoth else {
            liveOffset = nil
            completion()
            return
        }
        liveAnimator?.stopAnimation(true)
        #if DEBUG
        PerfJournal.append(String(format: "[SPLITSLIDE] release from %.0f to %.0f v=%.0f", from, target, velocity))
        #endif
        let distance = target - from
        let initial = abs(distance) > 1 ? velocity / distance : 0
        let spring = UISpringTimingParameters(dampingRatio: 1,
                                              initialVelocity: CGVector(dx: max(-20, min(20, initial)), dy: 0))
        let animator = UIViewPropertyAnimator(duration: 0.4, timingParameters: spring)
        animator.addAnimations { [weak self] in
            // The layer's transform, as `track` and `apply` set it: `UIView.transform` on a hosting
            // view lays it out again (the session-list agent, 23 November 2026). A view's own
            // layer is animated by the animator as its view's properties are.
            self?.chatHost.view.layer.setAffineTransform(CGAffineTransform(translationX: target, y: 0))
        }
        #if DEBUG
        let releasedAt = CACurrentMediaTime()
        #endif
        animator.addCompletion { [weak self] _ in
            guard let self else { return }
            #if DEBUG
            PerfJournal.append(String(format: "[SPLITSLIDE] landed at %.0f after %.0f ms", target, (CACurrentMediaTime() - releasedAt) * 1000))
            #endif
            self.liveAnimator = nil
            self.liveOffset = target
            self.displacement?.carried = target
            DispatchQueue.main.async {
                self.liveOffset = nil
                completion()
                self.settle()
            }
        }
        liveAnimator = animator
        animator.startAnimation()
    }

    private func setListHidden(_ hidden: Bool) {
        guard listHost.view.isHidden != hidden else { return }
        if isAppeared { listHost.beginAppearanceTransition(!hidden, animated: false) }
        listHost.view.isHidden = hidden
        if isAppeared { listHost.endAppearanceTransition() }
        // The container is the one place that knows: the list counts itself unseen while
        // hidden (`coveredListIdle`).
        RipulChatLayerState.setListHostHidden(hidden)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        if state.showsBoth {
            let listWidth = min(state.listWidth, bounds.width)
            place(listHost.view, in: CGRect(x: 0, y: 0, width: listWidth, height: bounds.height))
            separator.frame = CGRect(x: listWidth, y: 0, width: 1, height: bounds.height)
            separator.isHidden = false
            let chatX = listWidth + 1
            place(chatHost.view, in: CGRect(x: chatX, y: 0, width: max(1, bounds.width - chatX), height: bounds.height))
        } else {
            place(listHost.view, in: bounds)
            separator.isHidden = true
            place(chatHost.view, in: bounds)
        }
    }

    /// By bounds and centre, never `frame`: the chat's layer carries the slide's translation,
    /// and setting `frame` on a transformed view moves its centre to cancel it, so the chat sat
    /// over the list with the list showing (Test iPhone 12, 22 November 2026).
    private func place(_ child: UIView, in rect: CGRect) {
        let size = CGRect(origin: .zero, size: rect.size)
        if child.bounds != size { child.bounds = size }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if child.center != center { child.center = center }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        for host in visibleHosts { host.beginAppearanceTransition(true, animated: animated) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isAppeared = true
        for host in visibleHosts { host.endAppearanceTransition() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        for host in visibleHosts { host.beginAppearanceTransition(false, animated: animated) }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isAppeared = false
        for host in visibleHosts { host.endAppearanceTransition() }
    }

    private var visibleHosts: [UIViewController] {
        [listHost, chatHost].filter { !$0.view.isHidden }
    }
}

/// The screen's handle on a finger's slide (`AgentSplitContainer` stage 2): plain storage, so
/// using it renders nothing. `controller` is set while the container is on screen.
@MainActor
final class AgentSplitSlideDriver {
    weak var controller: AgentSplitContainerController? {
        didSet { controller?.displacement = displacement }
    }
    let displacement = SlideDisplacement()
    var isAvailable: Bool { controller != nil }
    var isLive: Bool { controller?.liveOffset != nil }

    func track(_ offset: CGFloat) { controller?.track(offset) }

    func finish(to target: CGFloat, velocity: CGFloat, completion: @escaping () -> Void) {
        guard let controller else { completion(); return }
        controller.finish(to: target, velocity: velocity, completion: completion)
    }
}
#endif
