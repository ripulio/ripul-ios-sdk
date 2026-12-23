import Combine
import SwiftUI

/// Window-owned coordination only. The editor and draft stay in their original
/// hosting controller; hosts opt in by supplying this environment value.
@MainActor
public final class RipulComposerChrome: ObservableObject {
    public struct Frame: Equatable {
        public var progress: CGFloat = 0
        public var bounce: CGFloat = 0
        public init(progress: CGFloat = 0, bounce: CGFloat = 0) {
            self.progress = progress; self.bounce = bounce
        }
    }
    /// Per-frame scroll fold progress and spring bounce. Stored without `@Published`
    /// so 120 Hz scroll ticks never broadcast `RipulComposerChrome.objectWillChange`
    /// to SwiftUI views; UIKit chrome hosts subscribe via `observeFrame` or
    /// `framePublisher`.
    public var frame = Frame() {
        didSet {
            guard frame != oldValue else { return }
            framePublisher.send(frame)
            var stale: [ObjectIdentifier] = []
            for (id, entry) in frameObservers {
                if entry.owner != nil { entry.notify(frame) }
                else { stale.append(id) }
            }
            for id in stale { frameObservers[id] = nil }
        }
    }
    /// Combine publisher for UIKit overlays (`KeyboardAttachedOverlay`) that need
    /// `frame` updates combined with other chrome properties without broadcasting
    /// `ObservableObject.objectWillChange`.
    public let framePublisher = CurrentValueSubject<Frame, Never>(Frame())
    /// True when the fold is at rest (fully open or compact, with no spring overshoot).
    public var isFrameSettled: Bool {
        frame.bounce == 0 && (frame.progress <= 0 || frame.progress >= 1)
    }
    private struct FrameObserver {
        weak var owner: AnyObject?
        let notify: (Frame) -> Void
    }
    private var frameObservers: [ObjectIdentifier: FrameObserver] = [:]
    /// Observe per-frame fold updates directly in UIKit without subscribing a SwiftUI
    /// view body to `RipulComposerChrome` via `@ObservedObject`.
    public func observeFrame(_ owner: AnyObject, _ observer: @escaping (Frame) -> Void) {
        frameObservers[ObjectIdentifier(owner)] = FrameObserver(owner: owner, notify: observer)
    }
    public func removeFrameObserver(_ owner: AnyObject) {
        frameObservers[ObjectIdentifier(owner)] = nil
    }
    @Published public var navigationFrame: CGRect = .zero
    /// Trailing width reserved inside the compact bottom row (e.g. for the
    /// shared trailing accessory pill holding Simulator / Waiting on You on
    /// compact iPhones) so the collapsed chat composer yields space cleanly
    /// along the same `frame.progress` curve without colliding or undocking.
    @Published public var compactTrailingInset: CGFloat = 0
    public var report: ((String) -> Void)?
    /// Expanded navigation clearance. Consumers observe this independently of
    /// display-frame progress so chat padding cannot retain a pre-navigation value.
    @Published public var contentBottomInset: CGFloat = 0
    /// True once the composer has collapsed into its compact pill, so the chat's
    /// bottom clearance drops the separate tab-bar row and the folded composer rows
    /// without republishing on intermediate animation frames.
    @Published public var isCollapsed = false
    public var requestExpand: (() -> Void)?
    #if canImport(UIKit)
    /// External scroll deltas from surfaces without a local `UIScrollView`
    /// (Remote Tabs authentic pages and fixed-viewport letterbox trackpads).
    public enum ExternalScrollMotion: Sendable {
        case began
        /// Finger movement in points: positive `dy` drags content down toward the top.
        case moved(CGVector)
        case lifted(coasting: Bool)
        case settled
    }
    /// Delivers external scroll deltas into the shared chrome tracker.
    public var remoteScroll: ((ExternalScrollMotion) -> Void)?
    /// A thumb on the composer or browser bar itself, for the host that owns
    /// the collapse: the drag, and how far the bar's centre descends from full
    /// to compact (`ComposerChromeLayout.pushTravel`).
    public var push: ((ScreenSwitcherPullModifier.ChromeDrag, CGFloat) -> Void)?
    /// Timestamp of the last bar-push end (and whether a push is active now),
    /// so lifting a thumb over a tappable capsule never triggers an edit tap.
    public var isPushing = false
    public var lastPushEnded: CFTimeInterval = 0
    public var isRecentlyPushed: Bool {
        isPushing || (lastPushEnded > 0 && CACurrentMediaTime() - lastPushEnded < 0.3)
    }
    #endif
    private var interactions = Set<String>()
    public var isInteracting: Bool { !interactions.isEmpty }
    public init() {}

    public func resetInteractions() { interactions.removeAll() }

    public func setInteraction(_ key: String, active: Bool) {
        if active { interactions.insert(key); requestExpand?() }
        else { interactions.remove(key) }
    }
}

/// The chat's composer chrome kept while the session list covers the chat
/// (`NativeChatPerformance.keepComposerChrome`), and resting meanwhile.
///
/// The Agents screen gave the chat `ripulComposerChrome = nil` while the list showed, so
/// every open flipped it back: the composer and its input re-ran their bodies and the
/// composer's hosting controller laid out again, 22-28 ms of the open's main thread on the
/// 15 Pro Max (17 November 2026). Kept, nothing in the chat's tree changes on an open. This
/// says what the nil said, to the few places that act on the chrome, without any body
/// reading it: the composer doesn't follow the bar's fold while resting, and is placed
/// again as it wakes.
@MainActor
public final class ComposerChromeRest {
    public private(set) var isResting = false
    private var wakers: [ObjectIdentifier: () -> Void] = [:]
    private static let all = NSHashTable<ComposerChromeRest>.weakObjects()

    public init() { Self.all.add(self) }

    /// Resting under the list (`keepComposerChrome`).
    func set(resting: Bool) {
        listResting = resting
        apply()
    }

    /// Another tab than Agents is chosen, as the shell sees it (`composerChromeKeptOffTab`). Set
    /// by the shell directly, not carried by the screen's root: a chat's own layer holds the
    /// roots it is given while its cover is up, so the screen never heard it was hidden, and the
    /// hidden composer followed every scroll frame of the other tab's bar (the Antigravity
    /// review of c4302ea0de, 22 November 2026).
    public static private(set) var offTab = false
    /// Fires whenever the workspace shell leaves or returns to the Agent tab.
    /// Observed by hidden Agent chrome hosts so a chat covered in `ChatOwnLayer`
    /// stops following shared `workspaceChrome` folds behind Home/other tabs.
    public static let offTabPublisher = PassthroughSubject<Bool, Never>()

    public static func setOffTab(_ off: Bool) {
        guard off != offTab else { return }
        offTab = off
        offTabPublisher.send(off)
        for rest in all.allObjects { rest.apply() }
    }

    private var listResting = false

    private func apply() {
        let resting = listResting || (Self.offTab && NativeChatPerformance.isEnabled(.composerChromeKeptOffTab))
        guard resting != isResting else { return }
        isResting = resting
        if !resting { for wake in wakers.values { wake() } }
    }

    /// Run when the chrome wakes, for as long as `owner` lives.
    func onWake(_ owner: AnyObject, _ action: @escaping () -> Void) {
        wakers[ObjectIdentifier(owner)] = action
    }

    func forget(_ owner: AnyObject) { wakers[ObjectIdentifier(owner)] = nil }
}

private struct ComposerChromeRestKey: EnvironmentKey {
    static let defaultValue: ComposerChromeRest? = nil
}

private struct ComposerChromeKey: EnvironmentKey {
    static let defaultValue: RipulComposerChrome? = nil
}
private struct ComposerClearanceChromeKey: EnvironmentKey {
    static let defaultValue: RipulComposerChrome? = nil
}
private struct ComposerCollapseKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}
private struct ComposerFoldingKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    public var ripulComposerChrome: RipulComposerChrome? {
        get { self[ComposerChromeKey.self] }
        set { self[ComposerChromeKey.self] = newValue }
    }
    /// Set with `keepComposerChrome`: whether the chrome is resting under the list. Read it
    /// in actions and UIKit updates, never in a body.
    public var composerChromeRest: ComposerChromeRest? {
        get { self[ComposerChromeRestKey.self] }
        set { self[ComposerChromeRestKey.self] = newValue }
    }
    /// Chrome whose clearance a retained chat keeps while its composer is
    /// detached (sessions list showing). Without it the web padding shrinks and
    /// regrows by the bar's height on every list round trip — the entry nod.
    public var composerClearanceChrome: RipulComposerChrome? {
        get { self[ComposerClearanceChromeKey.self] }
        set { self[ComposerClearanceChromeKey.self] = newValue }
    }
    /// How far the composer/companion bar has folded, 0 open to 1 compact: it changes in
    /// every frame of a fold. Read it only in the small views and modifiers that draw the fold
    /// (`ComposerFold`, `ComposerFoldHStack`, `ComposerFoldPadding` and the rest), never in
    /// the parent screen's own body: read there, each frame of a fold rebuilt the whole
    /// composer (13 November 2026, iPhone 17 Pro Max: 12-16 ms a frame).
    public var composerCollapse: CGFloat {
        get { self[ComposerCollapseKey.self] }
        set { self[ComposerCollapseKey.self] = newValue }
    }
    /// Whether the composer/companion bar has begun to fold (`composerCollapse > 0`): for a view
    /// that needs only that, which is then redrawn as a fold starts and ends, not in its frames.
    public var composerFolding: Bool {
        get { self[ComposerFoldingKey.self] }
        set { self[ComposerFoldingKey.self] = newValue }
    }
}

/// Per-overlay fold relay driven by `KeyboardAttachedOverlayController` only while
/// its screen is actually shown (and on-tab for `AgentView` inside `ChatOwnLayer`).
/// Isolates `ComposerChromeContent` from shared `workspaceChrome` `@Published` bursts
/// so hidden tabs (`AgentView`, `BrowserScreen`, `RemoteTabsScreen`) run 0 SwiftUI
/// body evaluations per 120 Hz scroll frame when "Minimise Bars on Scroll" is enabled.
@MainActor
final class ComposerFoldRelay: ObservableObject {
    @Published var progress: CGFloat = 0

    func setProgress(_ next: CGFloat) {
        guard abs(progress - next) > 0.0001 else { return }
        progress = next
    }
}

/// Only the composer/companion bar subtree observes display frames, never the web/chat host.
@MainActor
struct ComposerChromeContent<Content: View>: View {
    @ObservedObject var relay: ComposerFoldRelay
    let content: Content
    var body: some View {
        let progress = relay.progress
        content.environment(\.composerCollapse, progress)
            .environment(\.composerFolding, progress > 0)
            .transaction { if progress > 0 { $0.animation = nil } }
    }
}

/// An HStack whose spacing closes as the companion bar folds. The fold is read here, so a
/// frame of it redraws this stack and not the parent screen that built its content.
@available(iOS 16.0, macOS 14.0, *)
public struct ComposerFoldHStack<Content: View>: View {
    @Environment(\.composerCollapse) private var progress
    private let alignment: VerticalAlignment
    private let spacing: CGFloat
    private let collapsedSpacing: CGFloat
    private let content: Content
    public init(alignment: VerticalAlignment = .center, spacing: CGFloat, collapsedSpacing: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.spacing = spacing
        self.collapsedSpacing = collapsedSpacing
        self.content = content()
    }
    public var body: some View {
        HStack(alignment: alignment, spacing: spacing + (collapsedSpacing - spacing) * progress) { content }
    }
}

/// A VStack whose spacing closes as the companion bar folds (see `ComposerFoldHStack`).
@available(iOS 16.0, macOS 14.0, *)
public struct ComposerFoldVStack<Content: View>: View {
    @Environment(\.composerCollapse) private var progress
    private let alignment: HorizontalAlignment
    private let spacing: CGFloat
    private let content: Content
    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.alignment = alignment; self.spacing = spacing; self.content = content()
    }
    public var body: some View { VStack(alignment: alignment, spacing: spacing * (1 - progress)) { content } }
}

/// Padding that grows from nothing to `length` as the companion bar folds.
@available(iOS 16.0, macOS 14.0, *)
public struct ComposerFoldPadding: ViewModifier {
    @Environment(\.composerCollapse) private var progress
    let edges: Edge.Set
    let length: CGFloat
    public init(edges: Edge.Set, length: CGFloat) {
        self.edges = edges
        self.length = length
    }
    public func body(content: Content) -> some View { content.padding(edges, length * progress) }
}

/// The editor's height, from its text's height open to the compact pill's 36 points.
@available(iOS 16.0, macOS 14.0, *)
struct ComposerFoldEditorFrame: ViewModifier {
    @Environment(\.composerCollapse) private var progress
    let textHeight: CGFloat
    func body(content: Content) -> some View {
        let height = textHeight + (36 - textHeight) * progress
        content.frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
    }
}

/// Measure at the original size, then collapse the occupied space. The child
/// remains mounted with its natural layout, including menus and attachments.
@available(iOS 16.0, macOS 14.0, *)
public struct ComposerFoldLayout: Layout {
    public var progress: CGFloat
    public var horizontal = false
    public init(progress: CGFloat, horizontal: Bool = false) {
        self.progress = progress
        self.horizontal = horizontal
    }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let size = view.sizeThatFits(ProposedViewSize(width: horizontal ? nil : proposal.width, height: nil))
        return CGSize(width: size.width * (horizontal ? 1 - progress : 1),
                      height: size.height * (horizontal ? 1 : 1 - progress))
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        view.place(at: bounds.origin, anchor: .topLeading,
                   proposal: ProposedViewSize(width: horizontal ? nil : bounds.width, height: nil))
    }
}

@available(iOS 16.0, macOS 14.0, *)
public struct ComposerFold: ViewModifier {
    @Environment(\.composerCollapse) private var progress
    public var horizontal = false
    public init(horizontal: Bool = false) {
        self.horizontal = horizontal
    }
    public func body(content: Content) -> some View {
        ComposerFoldLayout(progress: progress, horizontal: horizontal) { content }
            .clipped().opacity(1 - progress)
            .allowsHitTesting(progress < 0.01)
            .accessibilityHidden(progress >= 0.01)
    }
}

/// User preference for whether scrolling folds the shared tab bar and chat composer.
///
/// Promoted out of `NativeChatPerformance` into UX Settings → Navigation & Bars while
/// keeping the migrated `.off` UserDefaults key (`ripul.nativeChatPerf.barsFollowScroll.off`)
/// so stale pre-Nov-15 `true` values cannot silently re-enable per-frame scroll folding.
public enum WorkspaceScrollChromeSettings {
    public static let barsFollowScrollKey = "ripul.nativeChatPerf.barsFollowScroll.off"
    public static let barsFollowScrollDefault = false
    public static let changed = Notification.Name("RipulWorkspaceScrollChromeSettingsChanged")

    /// Whether scrolling down minimises the tab bar and chat composer. Answered from an
    /// in-memory cache invalidated whenever UserDefaults or this setting changes.
    public static var barsFollowScroll: Bool {
        cache.value {
            readFlag(UserDefaults.standard.object(forKey: barsFollowScrollKey)) ?? barsFollowScrollDefault
        }
    }

    public static func notifyChanged() {
        NotificationCenter.default.post(name: changed, object: nil)
    }

    private static let cache = ValueCache()

    private static func readFlag(_ value: Any?) -> Bool? {
        if let bool = value as? Bool { return bool }
        guard let text = value as? String else { return nil }
        switch text.lowercased() {
        case "yes", "true", "1": return true
        case "no", "false", "0": return false
        default: return nil
        }
    }

    private final class ValueCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cached: Bool?
        private var generation: UInt64 = 0
        private var observers: [NSObjectProtocol] = []

        init() {
            let center = NotificationCenter.default
            for name in [WorkspaceScrollChromeSettings.changed, NativeChatPerformance.changed, UserDefaults.didChangeNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                    self?.clear()
                })
            }
        }

        func value(_ read: () -> Bool) -> Bool {
            lock.lock()
            if let known = cached { lock.unlock(); return known }
            let seen = generation
            lock.unlock()
            let answer = read()
            lock.lock()
            if generation == seen { cached = answer }
            lock.unlock()
            return answer
        }

        func clear() {
            lock.lock()
            cached = nil
            generation &+= 1
            lock.unlock()
        }
    }
}
