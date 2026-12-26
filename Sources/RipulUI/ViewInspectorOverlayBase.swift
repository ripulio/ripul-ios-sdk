#if os(iOS)
import SwiftUI
#endif
#if os(iOS)
import UIKit
#endif
#if os(iOS)
import WebKit
#endif
#if os(iOS)
import ObjectiveC
#endif
#if os(iOS)
#else
import SwiftUI
#endif

#if os(iOS)
#endif

#if os(iOS)
/// Whether `.uiKitIdentifier` puts its marker view in the tree.
///
/// Each marker is a `UIViewRepresentable`, and SwiftUI hosts each in three layers (a clip as
/// wide as its container, a platform-view host and the view). On the 15 Pro Max a session row
/// held about ten, 30 of its 40 layers (`layerCensus=row`, 17 November 2026), and there are
/// some 1,900 in the app. With `ripul.uiKitStamps.lazy` on (`ripul://perf?uiKitStamps=lazy`,
/// from the next launch), markers are made only while something uses them:
///
/// - a native tool call (inspect, query, tap, wait, type, scroll…) turns them on and waits
///   for them to be drawn before it runs (`ready()`, from `AgentBridge.invokeNativeTool`);
/// - the View Inspector turns them on as it opens;
/// - any read of the registry keeps them on;
/// - 60 s with no read takes them out again.
///
/// The identifier stays on the accessibility element either way.
///
/// On by default since 17 November 2026. On the 15 Pro Max a session row went from 40.3
/// layers to 12.8, the open's worst main-thread step from 30-62 ms to 23-33, and opening and
/// swiping back from a chat had about half the "Complex Layer Tree" late frames (101 against
/// 49 in two interleaved pairs) and 27% less late time; list flicks were level. Every agent
/// tool and the View Inspector worked from cold. `ripul://perf?uiKitStamps=on` makes markers
/// always (from the next launch), `default` goes back to this.
@MainActor
@Observable
public final class UIKitIdentifierStamps {
    public static let shared = UIKitIdentifierStamps()
    public nonisolated static let lazyKey = "ripul.uiKitStamps.lazy"
    /// Read once, at launch.
    public nonisolated static let lazy = UserDefaults.standard.object(forKey: lazyKey) as? Bool ?? true
    /// Native tools that never read the registry, so they don't turn markers on.
    public static let toolsThatNeverLookUp: Set<String> = [
        "open_app_url", "perf_journal", "layer_animations", "touch", "screen_frame",
    ]
    /// How long markers stay with nothing reading them.
    static let quiet: TimeInterval = 60
    /// Markers are made now. Observed by every marker's slot, so they come and go together.
    public private(set) var wanted = false
    @ObservationIgnored private var lastWant: CFTimeInterval = 0
    @ObservationIgnored private var expiry: DispatchWorkItem?

    /// Called by every registry read: markers on, and kept on for another `quiet` seconds.
    package nonisolated static func want() {
        guard lazy else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated { shared.keep() }
        } else {
            DispatchQueue.main.async { shared.keep() }
        }
    }

    /// Markers on, and drawn, before a lookup runs: the frames that add them come first.
    public static func ready() async {
        guard lazy else { return }
        let wasOn = shared.wanted
        shared.keep()
        guard !wasOn else { return }
        // The slots' bodies, the platform views' creation and their first layout, which
        // registers them: wait until the registry stops growing. A fixed 80 ms left the tab
        // bar's ids out of a first lookup on the 15 Pro Max (17 November 2026).
        let started = CACurrentMediaTime()
        var last = -1
        while CACurrentMediaTime() - started < 0.6 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            let count = UIKitIdentifierRegistry.shared.count
            if count > 0, count == last { break }
            last = count
        }
        PerfJournal.append(String(format: "[STAMPS] on for a lookup: %d markers in %.0f ms",
                                  last, (CACurrentMediaTime() - started) * 1000))
    }

    private func keep() {
        lastWant = CACurrentMediaTime()
        if !wanted { wanted = true }
        guard expiry == nil else { return }
        scheduleExpiry(after: Self.quiet)
    }

    private func scheduleExpiry(after delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.expiry = nil
                let idle = CACurrentMediaTime() - self.lastWant
                if idle >= Self.quiet {
                    self.wanted = false
                    PerfJournal.append("[STAMPS] off after \(Int(Self.quiet)) s unread")
                } else {
                    self.scheduleExpiry(after: Self.quiet - idle)
                }
            }
        }
        expiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Whether a marker is made now.
    static var makes: Bool { !lazy || shared.wanted }
}
#endif

#if os(iOS)
public final class UIKitIdentifierRegistry {
    public static let shared = UIKitIdentifierRegistry()
    private let map = NSMapTable<UIView, NSString>.weakToStrongObjects()

    public func register(_ view: UIView, identifier: String) {
        map.setObject(identifier as NSString, forKey: view)
    }

    /// How many registered markers are in a window now.
    var count: Int {
        var live = 0
        let enumerator = map.keyEnumerator()
        while let view = enumerator.nextObject() as? UIView {
            if view.window != nil { live += 1 }
        }
        return live
    }

    public func identifier(for view: UIView) -> String? {
        UIKitIdentifierStamps.want()
        return map.object(forKey: view) as String?
    }

    /// Every live, visible stamp registered under `identifier` (case-insensitive), in the
    /// host's windows only — never the SDK's own chrome. SwiftUI places a stamp's host
    /// view as a SIBLING of the scaffolding that adopted the same id, not beneath it, so
    /// finding "the stamp for this id" has to ask the registry rather than walk down.
    package func views(withIdentifier identifier: String) -> [UIView] {
        views { $0.caseInsensitiveCompare(identifier) == .orderedSame }
    }

    /// Stamps whose id names a PART of `identifier` (`<identifier>.label`, `.title`, …).
    package func views(withIdentifierPrefix identifier: String) -> [UIView] {
        let prefix = identifier.lowercased() + "."
        return views { $0.lowercased().hasPrefix(prefix) }
    }

    private func views(where matches: (String) -> Bool) -> [UIView] {
        UIKitIdentifierStamps.want()
        var found: [UIView] = []
        let enumerator = map.keyEnumerator()
        while let view = enumerator.nextObject() as? UIView {
            // No alpha test: a stamp is an invisible marker view, so "visible" filtering
            // discarded every one of them (0.7.146's trace: own=[] parts=[]). Hidden and
            // occluded are the same tests `matches(at:)` applies.
            guard let window = view.window, !view.isHidden,
                  window.accessibilityIdentifier != RipulInspection.excludedOverlayWindowIdentifier,
                  !(window is RipulChromeWindow),
                  let id = map.object(forKey: view) as String?, matches(id),
                  !Self.isOccludedByAncestor(view) else { continue }
            found.append(view)
        }
        return found
    }

    /// Find the identifier whose registered view best matches `windowPoint`.
    ///
    /// Two-pass algorithm:
    /// 1. Collect all stamper views whose frame contains the point.
    /// 2. Compare by **Z-order first** (frontmost wins), then by **area**
    ///    (smallest wins among views at the same Z-level).
    ///
    /// Z-order is determined by walking each view's superview chain to the
    /// window root and recording the subview index at each level. Comparing
    /// these index-paths lexicographically (from root to leaf) tells us which
    /// view is rendered in front — exactly like comparing layer order in a
    /// depth-first traversal.
    package func bestMatch(at windowPoint: CGPoint, in targetWindow: UIWindow? = nil) -> (identifier: String, view: UIView)? {
        matches(at: windowPoint, in: targetWindow).first
    }

    /// All registered stamps containing `windowPoint`, front-to-back — the same ordering
    /// `bestMatch` resolves by (frontmost, then tightest). Surfacing the full list lets the
    /// inspector show nested stamps (a row AND its title/subtitle) from a single tap, so
    /// sub-element ids are discoverable even when the finger lands on the outer stamp.
    package func matches(at windowPoint: CGPoint, in targetWindow: UIWindow? = nil) -> [(identifier: String, view: UIView)] {
        struct Candidate {
            let view: UIView
            let identifier: String
            let area: CGFloat
            let zPath: [Int]   // root-to-leaf subview indices
        }

        UIKitIdentifierStamps.want()
        var candidates: [Candidate] = []
        let enumerator = map.keyEnumerator()
        while let view = enumerator.nextObject() as? UIView {
            guard let window = view.window, !view.isHidden else { continue }
            if let targetWindow, window !== targetWindow { continue }
            // Never match the SDK's own chrome. The explorer stamps 19 of its
            // own views — the HUD, the fire pill — and the overlay window is
            // full-screen and aligned with the host's, so a point over any of
            // them matched an inspector stamp as though it were app content:
            // the reticule could select itself, name its own pill as the
            // element, and (since the tighter box wins) steal the outline from
            // whatever was actually under the cursor. Every geometric walk
            // guards this with `isInspectorOwnView`; the spatial registry never
            // did.
            guard window.accessibilityIdentifier != RipulInspection.excludedOverlayWindowIdentifier,
                  !(window is RipulChromeWindow) else { continue }
            let bounds = view.bounds
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let frame = view.convert(bounds, to: nil)
            guard frame.contains(windowPoint) else { continue }
            guard !Self.isOccludedByAncestor(view) else { continue }
            guard let id = map.object(forKey: view) as? String else { continue }
            let area = frame.width * frame.height
            let zPath = Self.zOrderPath(of: view)
            candidates.append(Candidate(view: view, identifier: id, area: area, zPath: zPath))
        }

        // Sort: higher z-order first, then smaller area first
        candidates.sort { a, b in
            let cmp = Self.compareZPaths(a.zPath, b.zPath)
            if cmp != 0 { return cmp > 0 }  // higher z-order wins
            return a.area < b.area           // smaller area wins as tiebreaker
        }

        return candidates.map { ($0.identifier, $0.view) }
    }

    /// Build a root-to-leaf array of subview indices for Z-order comparison.
    private static func zOrderPath(of view: UIView) -> [Int] {
        var path: [Int] = []
        var current = view
        while let parent = current.superview {
            let idx = parent.subviews.firstIndex(of: current) ?? 0
            path.append(idx)
            current = parent
        }
        path.reverse()
        return path
    }

    /// Compare two z-order paths lexicographically.
    /// Returns >0 if `a` is in front, <0 if `b` is in front, 0 if equal.
    private static func compareZPaths(_ a: [Int], _ b: [Int]) -> Int {
        let len = min(a.count, b.count)
        for i in 0..<len {
            if a[i] != b[i] { return a[i] - b[i] }
        }
        // Deeper view is "inside" the shallower one — treat deeper as in front
        return a.count - b.count
    }

    /// Whether `a` renders in front of `b` — the same lexicographic z-path
    /// comparison `matches(at:)` sorts by, exposed so the inspector can tell
    /// "the stamp is on top of what hitTest returned" from "hitTest is right
    /// and the stamp is behind it".
    package static func isInFront(_ a: UIView, of b: UIView) -> Bool {
        compareZPaths(zOrderPath(of: a), zOrderPath(of: b)) > 0
    }

    /// Returns true if any ancestor of `view` is effectively invisible
    /// (hidden or alpha ≈ 0). This filters out views inside always-mounted
    /// but invisible layers (e.g. `.opacity(0)` screens in a ZStack).
    private static func isOccludedByAncestor(_ view: UIView) -> Bool {
        var current = view.superview
        while let v = current {
            if v.isHidden || v.alpha < 0.01 { return true }
            current = v.superview
        }
        return false
    }
}
#endif

#if os(iOS)
private struct UIKitIdentifierStamper: UIViewRepresentable {
    let identifier: String
    var tokenColors: [RipulDeclaredTokenColor] = []

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        // Not hidden — needs a valid frame for spatial lookup.
        // Fully transparent so it's invisible.
        v.backgroundColor = .clear
        v.alpha = 0.01
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // Register ourselves. Our frame matches the content's frame
        // because .background() sizes us to fit.
        UIKitIdentifierRegistry.shared.register(uiView, identifier: identifier)
        // Also carry the id on the view itself: the stamper is not an accessibility
        // element (VoiceOver ignores it), but the plain-UIView id makes the stamp
        // visible to hierarchy scans — the audit's descendant walk and
        // accessibilityIdInTree — not just the spatial lookup.
        uiView.accessibilityIdentifier = identifier
        // Re-stored on every update so a theme change (which re-renders SwiftUI and
        // re-runs this) refreshes the declared colours to the current resolve.
        uiView.ripulDeclaredTokenColors = tokenColors
    }
}
#endif

#if os(iOS)
public extension View {
    /// Assigns a logical identifier visible to the View Inspector.
    /// Uses a background UIView registered in a spatial lookup — the inspector
    /// finds the tightest match at the cursor point, no tree walking needed.
    ///
    /// `tokenColors` optionally declares the token-tagged colours this SwiftUI content
    /// renders with (property label → the host's UIColor), so the inspector's
    /// Design-token section works for SwiftUI elements — their drawn colours live in
    /// layers the host's token provider can't otherwise reach:
    ///
    ///     Text(title)
    ///         .foregroundColor(SwiftUI.Color(Color.Component.rowTitle))
    ///         .uiKitIdentifier("screen.row.title",
    ///                          tokenColors: ["Text colour": Color.Component.rowTitle])
    func uiKitIdentifier(_ identifier: String,
                         tokenColors: KeyValuePairs<String, UIColor> = [:]) -> some View {
        uiKitIdentifier(identifier, declaredColours: tokenColors.map { RipulDeclaredTokenColor(property: $0.key, color: $0.value) })
    }

    /// A compound control can expose separate assignments for each of its rendered parts.
    func uiKitIdentifier(_ identifier: String, declaredColours: [RipulDeclaredTokenColor]) -> some View {
        self.accessibilityIdentifier(identifier)
            .background(UIKitIdentifierStampSlot(identifier: identifier, tokenColors: declaredColours))
    }
}
#endif

#if os(iOS)
/// The marker, or nothing while `UIKitIdentifierStamps` leaves markers out.
private struct UIKitIdentifierStampSlot: View {
    let identifier: String
    let tokenColors: [RipulDeclaredTokenColor]

    var body: some View {
        if UIKitIdentifierStamps.makes {
            UIKitIdentifierStamper(identifier: identifier, tokenColors: tokenColors)
        }
    }
}
#endif

#if os(iOS)
#else
public extension View {
    func uiKitIdentifier(_ identifier: String) -> some View {
        self.accessibilityIdentifier(identifier)
    }
}
#endif
