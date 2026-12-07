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
    @Published public var frame = Frame()
    @Published public var navigationFrame: CGRect = .zero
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
    /// A thumb on the composer itself, for the host that owns the collapse:
    /// the drag, and how far the composer's centre descends from full to
    /// compact (`ComposerChromeLayout.pushTravel`).
    public var push: ((ScreenSwitcherPullModifier.ChromeDrag, CGFloat) -> Void)?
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
    public static func setOffTab(_ off: Bool) {
        guard off != offTab else { return }
        offTab = off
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
    /// How far the composer has folded, 0 open to 1 compact: it changes in every frame of
    /// a fold. Read it only in the small views and modifiers that draw the fold
    /// (`ComposerFold`, `ComposerFoldHStack`, `ComposerFoldPadding` and the rest), never in
    /// the composer's own body: read there, each frame of a fold rebuilt the whole
    /// composer (13 November 2026, iPhone 17 Pro Max: 12-16 ms a frame).
    var composerCollapse: CGFloat {
        get { self[ComposerCollapseKey.self] }
        set { self[ComposerCollapseKey.self] = newValue }
    }
    /// Whether the composer has begun to fold (`composerCollapse > 0`): for a view that
    /// needs only that, which is then redrawn as a fold starts and ends, not in its frames.
    var composerFolding: Bool {
        get { self[ComposerFoldingKey.self] }
        set { self[ComposerFoldingKey.self] = newValue }
    }
}

/// Only the composer subtree observes display frames, never the web/chat host.
@MainActor
struct ComposerChromeContent<Content: View>: View {
    @ObservedObject var chrome: RipulComposerChrome
    let content: Content
    var body: some View {
        let progress = NativeChatPerformance.foldPartFollows("composer") ? chrome.frame.progress : 0
        content.environment(\.composerCollapse, progress)
            .environment(\.composerFolding, progress > 0)
            .transaction { if chrome.frame.progress > 0 { $0.animation = nil } }
    }
}

/// An HStack whose spacing closes as the composer folds. The fold is read here, so a
/// frame of it redraws this stack and not the composer that built its content.
@available(iOS 16.0, macOS 14.0, *)
struct ComposerFoldHStack<Content: View>: View {
    @Environment(\.composerCollapse) private var progress
    private let alignment: VerticalAlignment
    private let spacing: CGFloat
    private let content: Content
    init(alignment: VerticalAlignment = .center, spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.alignment = alignment; self.spacing = spacing; self.content = content()
    }
    var body: some View { HStack(alignment: alignment, spacing: spacing * (1 - progress)) { content } }
}

/// A VStack whose spacing closes as the composer folds (see `ComposerFoldHStack`).
@available(iOS 16.0, macOS 14.0, *)
struct ComposerFoldVStack<Content: View>: View {
    @Environment(\.composerCollapse) private var progress
    private let alignment: HorizontalAlignment
    private let spacing: CGFloat
    private let content: Content
    init(alignment: HorizontalAlignment = .center, spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.alignment = alignment; self.spacing = spacing; self.content = content()
    }
    var body: some View { VStack(alignment: alignment, spacing: spacing * (1 - progress)) { content } }
}

/// Padding that grows from nothing to `length` as the composer folds.
@available(iOS 16.0, macOS 14.0, *)
struct ComposerFoldPadding: ViewModifier {
    @Environment(\.composerCollapse) private var progress
    let edges: Edge.Set
    let length: CGFloat
    func body(content: Content) -> some View { content.padding(edges, length * progress) }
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
struct ComposerFoldLayout: Layout {
    var progress: CGFloat
    var horizontal = false
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let size = view.sizeThatFits(ProposedViewSize(width: horizontal ? nil : proposal.width, height: nil))
        return CGSize(width: size.width * (horizontal ? 1 - progress : 1),
                      height: size.height * (horizontal ? 1 : 1 - progress))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        view.place(at: bounds.origin, anchor: .topLeading,
                   proposal: ProposedViewSize(width: horizontal ? nil : bounds.width, height: nil))
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct ComposerFold: ViewModifier {
    @Environment(\.composerCollapse) private var progress
    var horizontal = false
    func body(content: Content) -> some View {
        ComposerFoldLayout(progress: progress, horizontal: horizontal) { content }
            .clipped().opacity(1 - progress)
            .allowsHitTesting(progress < 0.01)
            .accessibilityHidden(progress >= 0.01)
    }
}
