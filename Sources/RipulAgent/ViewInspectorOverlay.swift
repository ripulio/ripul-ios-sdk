#if os(iOS)
import SwiftUI
import UIKit
import WebKit
import ObjectiveC

/// Tag stamped by `RipulViewExplorer` on its overlay host view so the inspector's
/// hit-walks can recognise and skip their own subtree (arbitrary, collision-unlikely).
let ripulViewExplorerOverlayTag = 0x5249_5055   // "RIPU"

/// Marketing version of the RipulAgent SDK, surfaced in the inspector's copy output as `sdk: …`
/// so we can always tell which build is actually running on the device. Bump on every release.
let ripulSDKVersion = "0.7.186"

// MARK: - View Inspector Overlay
//
// Native equivalent of the web ElementDebuggerOverlay. When active, a
// transparent full-screen layer captures touches. A virtual cursor (crosshair)
// tracks relative finger movement (Jump-Desktop style) so the target is never
// occluded by the thumb. The UIView under the cursor is highlighted and its
// properties are shown in a draggable HUD.

// MARK: - UIKit Identifier Registry
//
// SwiftUI views ≠ UIKit views. There's no reliable way to map from the UIKit
// view that hitTest returns to the SwiftUI view that had .uiKitIdentifier().
//
// Simple approach: each .uiKitIdentifier() modifier inserts a tiny background
// UIView that registers itself (with its window-space frame) in a global registry.
// When the inspector needs to resolve an identifier at a point, it iterates all
// registered views and picks the smallest frame containing that point — like the
// web inspector's elementsFromPoint() finding the tightest data-ui match.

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
    nonisolated static func want() {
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
    func views(withIdentifier identifier: String) -> [UIView] {
        views { $0.caseInsensitiveCompare(identifier) == .orderedSame }
    }

    /// Stamps whose id names a PART of `identifier` (`<identifier>.label`, `.title`, …).
    func views(withIdentifierPrefix identifier: String) -> [UIView] {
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
    func bestMatch(at windowPoint: CGPoint, in targetWindow: UIWindow? = nil) -> (identifier: String, view: UIView)? {
        matches(at: windowPoint, in: targetWindow).first
    }

    /// All registered stamps containing `windowPoint`, front-to-back — the same ordering
    /// `bestMatch` resolves by (frontmost, then tightest). Surfacing the full list lets the
    /// inspector show nested stamps (a row AND its title/subtitle) from a single tap, so
    /// sub-element ids are discoverable even when the finger lands on the outer stamp.
    func matches(at windowPoint: CGPoint, in targetWindow: UIWindow? = nil) -> [(identifier: String, view: UIView)] {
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
    static func isInFront(_ a: UIView, of b: UIView) -> Bool {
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

// MARK: - Inspected View Model

struct InspectedView {
    let view: UIView
    let className: String
    let accessibilityId: String?
    let accessibilityLabel: String?
    let frame: CGRect
    let frameInWindow: CGRect
    let backgroundColor: UIColor?
    let alpha: CGFloat
    let isHidden: Bool
    let clipsToBounds: Bool
    let tag: Int
    let layer: LayerInfo
    let childCount: Int
    let depth: Int

    // Source-finding hints. UIKit screens rarely set accessibilityIdentifier, so
    // these give other ways to locate the element in code.
    let text: String?                  // UILabel / UIButton / UITextField / UITextView
    let imageName: String?             // SF Symbol or asset name (best-effort)
    let owningViewController: String?  // nearest VC up the responder chain → the file
    let viewControllerChain: [String]  // full VC chain, nearest first
    let controlActions: [String]       // "TargetClass.selector" for UIControl targets
    let restorationIdentifier: String?
    let container: String?             // nearest app-defined ancestor view (e.g. a cell)
    let propertyRef: String?           // "Owner.property" if a VC/cell holds this view (IBOutlet or stored prop)
    let nativeLabelCapture: NativeLabelIdentity.Capture?
    let enclosingControl: String?      // nearest UIControl up the tree + its id ("UIButton [addShift.save]")
                                       // — a tap lands on a button's gradient/image subview, not the button
    let hitLeafClass: String?          // the actual view under the finger when it differs from the
                                       // inspected element (i.e. selection was promoted to a control)
    let registryStamps: [String]       // ALL .uiKitIdentifier stamps under the tap point, front-to-back
    /// The tightest thing at this point that can actually be PRESSED, when it
    /// isn't the selected element itself. Two masters, two answers: the theme
    /// tools want the closest element whether or not it is interactive, and
    /// actuation wants the closest thing a tap would drive. Collapsing those
    /// into one value is what made a panel highlight while a stamp got pressed
    /// — every attempt to satisfy one consumer quietly stole from the other.
    /// Surfaced whenever they diverge so the difference is visible rather than
    /// deduced from the aftermath.
    let actionableSummary: String?
    /// Whether `accessibilityId` was borrowed from an ancestor rather than set
    /// on this element — computed at inspect time, where the main-actor view
    /// hierarchy is available.
    let identifierIsInherited: Bool
                                       // (first = the resolved one) — makes nested sub-element ids
                                       // discoverable from a single tap on a SwiftUI row
    let registryMatchView: UIView?     // the resolved stamp's own view — carries the declared token
                                       // colours for a SwiftUI element (ripulDeclaredTokenColors)
    /// The Appearance section as text, read when the view was inspected: the tokens that
    /// style the element, or the sentence that says why none can be named.
    var appearanceLines: [String] = []

    /// The view the Design-token section should read: the resolved stamp when a SwiftUI
    /// element was selected (its declared token colours live there), else the inspected view.
    var tokenAnchorView: UIView { registryMatchView ?? view }

    struct LayerInfo {
        let cornerRadius: CGFloat
        let borderWidth: CGFloat
        let borderColor: UIColor?
        let shadowRadius: CGFloat
        let shadowOpacity: Float
    }

    @MainActor static func inspect(_ view: UIView, depth: Int = 0, resolvedIdentifier: String? = nil, hitLeaf: UIView? = nil, registryStamps: [String] = [], registryMatchView: UIView? = nil, actionableSummary: String? = nil) -> InspectedView {
        let rawClassName = String(describing: type(of: view))
        // A tap that resolves a SwiftUI stamp often lands on the stamp's own host container —
        // "UIKitPlatformViewHost<…UIKitIdentifierStamper>" is inspector plumbing, not the
        // user's element. Present it as what it semantically is.
        let className = rawClassName.contains("UIKitIdentifierStamper") ? "SwiftUI element" : rawClassName
        let frameInWindow = view.convert(view.bounds, to: nil)
        // The leaf's OWN identifier first (a UIKit accessibilityIdentifier set in code), then the
        // SwiftUI spatial-registry match (.uiKitIdentifier). Previously only the latter was used, so
        // UIKit identifiers never surfaced. Finally, for a bounded SwiftUI cell/leaf (List/Form rows
        // arrive as a bare `CellHostingView`), recover a standard SwiftUI `.accessibilityIdentifier`
        // from the accessibility tree — it lives on the row's accessibility element, not the cell's
        // own `accessibilityIdentifier`, so without this it never showed.
        let resolvedId = nonEmpty(view.accessibilityIdentifier)
            ?? resolvedIdentifier
            ?? (isSwiftUIHostedLeaf(view) ? accessibilityIdInTree(view) : nil)
        let vcChain = viewControllerChain(of: view)
        var info = InspectedView(
            view: view,
            className: className,
            accessibilityId: resolvedId,
            accessibilityLabel: view.accessibilityLabel ?? nearestControlLabel(of: view),
            frame: view.frame,
            frameInWindow: frameInWindow,
            backgroundColor: view.backgroundColor,
            alpha: view.alpha,
            isHidden: view.isHidden,
            clipsToBounds: view.clipsToBounds,
            tag: view.tag,
            layer: LayerInfo(
                cornerRadius: view.layer.cornerRadius,
                borderWidth: view.layer.borderWidth,
                borderColor: view.layer.borderColor.map { UIColor(cgColor: $0) },
                shadowRadius: view.layer.shadowRadius,
                shadowOpacity: view.layer.shadowOpacity
            ),
            childCount: view.subviews.count,
            depth: depth,
            text: NativeTabTitleTheme.identifier(for: view, resolvedIdentifier: resolvedId).flatMap { NativeTabTitleTheme.title(for: $0) } ?? textContent(of: view),
            imageName: imageName(of: view),
            owningViewController: vcChain.first,
            viewControllerChain: vcChain,
            controlActions: controlActions(of: view),
            restorationIdentifier: nonEmpty(view.restorationIdentifier),
            container: nearestAppView(of: view, excluding: className),
            propertyRef: propertyReference(of: view),
            nativeLabelCapture: (view as? UILabel).map { NativeLabelTheme.capture($0) },
            enclosingControl: nearestControl(of: view, excluding: className),
            hitLeafClass: hitLeaf.map { String(describing: type(of: $0)) },
            registryStamps: registryStamps,
            actionableSummary: actionableSummary,
            identifierIsInherited: Self.identifierIsInherited(view),
            registryMatchView: registryMatchView
        )
        info.appearanceLines = RipulTokenInspector.readout(for: info.tokenAnchorView, selected: view).lines
        return info
    }

    /// The nearest `UIControl` at or above `view` (its own class if `view` is one), with its
    /// accessibilityIdentifier — so a tap on a button's internal gradient/image subview still
    /// reports the button (e.g. "UIButton [addShift.save]"). nil when nothing above is a control,
    /// or when the control IS `view` itself (already the class shown).
    static func nearestControl(of view: UIView, excluding ownClassName: String) -> String? {
        var v: UIView? = view
        while let cur = v {
            if let control = cur as? UIControl {
                let cls = String(describing: type(of: control))
                if cur === view && cls == ownClassName { return nil }   // the leaf already IS the control
                if let id = nonEmpty(control.accessibilityIdentifier) { return "\(cls) [\(id)]" }
                return cls
            }
            v = cur.superview
        }
        return nil
    }

    /// The accessibilityLabel of the nearest enclosing control — so a tapped subview inherits the
    /// button's VoiceOver label as a hint.
    static func nearestControlLabel(of view: UIView) -> String? {
        var v: UIView? = view.superview
        while let cur = v {
            if cur is UIControl, let label = nonEmpty(cur.accessibilityLabel) { return label }
            v = cur.superview
        }
        return nil
    }

    // MARK: Source-finding extractors

    /// Visible text of the common text-bearing controls.
    @MainActor static func textContent(of v: UIView) -> String? {
        // SecureField's UIKit value is plaintext even though its pixels are masked.
        // Never expose it (or text in its internal subviews) through inspection.
        var ancestor: UIView? = v
        while let current = ancestor {
            if let field = current as? UITextField, field.isSecureTextEntry {
                return current === v ? nonEmpty(field.placeholder) : nil
            }
            ancestor = current.superview
        }
        if let id = NativeTabTitleTheme.identifier(for: v) { return NativeTabTitleTheme.title(for: id) }
        if let l = v as? UILabel { return nonEmpty(l.text) }
        if let f = v as? UITextField { return nonEmpty(f.text) ?? nonEmpty(f.placeholder) }
        if let t = v as? UITextView { return nonEmpty(t.text) }
        if let b = v as? UIButton { return nonEmpty(b.title(for: .normal)) ?? nonEmpty(b.titleLabel?.text) }
        return nil
    }

    /// SF Symbol or asset name for image-bearing views, best-effort.
    static func imageName(of v: UIView) -> String? {
        let image: UIImage?
        if let iv = v as? UIImageView { image = iv.image }
        else if let b = v as? UIButton { image = b.image(for: .normal) ?? b.currentImage }
        else { image = nil }
        guard let img = image else { return nil }
        return symbolOrAssetName(from: img)
    }

    /// Crash-safe: parse `UIImage.description` (string ops only — no private KVC)
    /// for an SF Symbol or asset name. Returns nil when the description carries
    /// none. Only the precise markers are trusted (the loose "name = " form
    /// false-matched non-name tokens in configuration dumps), and the result is
    /// validated so structural noise never leaks through as a fake asset name.
    static func symbolOrAssetName(from image: UIImage) -> String? {
        let desc = image.description
        for marker in ["named(", "name: '", "systemName: "] {
            guard let r = desc.range(of: marker) else { continue }
            let stop = CharacterSet(charactersIn: "',)>= \n\t")
            let scalars = desc[r.upperBound...].unicodeScalars.prefix { !stop.contains($0) }
            let name = String(String.UnicodeScalarView(scalars))
            if isPlausibleAssetName(name) { return name }
        }
        return nil
    }

    /// Guards against `UIImage.description` noise being shown as a real name.
    static func isPlausibleAssetName(_ s: String) -> Bool {
        guard s.count >= 2, s.count <= 64 else { return false }
        if s.rangeOfCharacter(from: CharacterSet(charactersIn: ":=(){}<>,;")) != nil { return false }
        return s.rangeOfCharacter(from: .letters) != nil   // reject pure numbers / hex
    }

    /// Nearest ancestor (or the view itself) whose class is defined in the app
    /// bundle — typically a UITableViewCell / UICollectionViewCell subclass or a
    /// custom view. That class name is the most greppable handle for views that
    /// carry no text/identifier. `excluding` skips it when it equals the leaf's
    /// own class (already shown as Class).
    static func nearestAppView(of v: UIView, excluding ownClass: String) -> String? {
        var cur: UIView? = v
        while let c = cur {
            if Bundle(for: type(of: c)) == Bundle.main {
                let name = String(describing: type(of: c))
                if name != ownClass { return name }
            }
            cur = c.superview
        }
        return nil
    }

    /// "TargetClass.selector" for every target/action wired on a UIControl — the
    /// most direct way to jump to the handler in source.
    static func controlActions(of v: UIView) -> [String] {
        guard let c = v as? UIControl else { return [] }
        let events: [UIControl.Event] = [.touchUpInside, .primaryActionTriggered, .valueChanged,
                                         .editingChanged, .editingDidBegin, .editingDidEnd,
                                         .editingDidEndOnExit, .touchDown, .touchUpOutside]
        var out: [String] = []
        for target in c.allTargets {
            let tName = String(describing: type(of: target))
            for ev in events {
                for sel in c.actions(forTarget: target, forControlEvent: ev) ?? [] {
                    let entry = "\(tName).\(sel)"
                    if !out.contains(entry) { out.append(entry) }
                }
            }
        }
        return out
    }

    /// View-controller classes up the responder chain, nearest first. The first
    /// entry is the controller whose view hosts this element — i.e. the file.
    static func viewControllerChain(of v: UIView) -> [String] {
        var out: [String] = []
        var responder: UIResponder? = v
        while let r = responder {
            if let vc = r as? UIViewController {
                out.append(String(describing: type(of: vc)))
            }
            responder = r.next
        }
        return out
    }

    /// "Owner.property" when a view controller or app-defined ancestor view holds
    /// this view in a stored property (almost always an @IBOutlet, occasionally a
    /// plain stored var). Pure runtime reflection over the app's own class layers —
    /// no annotation, no build step. An outlet name is unique within its owner and
    /// directly greppable, so this is usually the most precise source handle.
    static func propertyReference(of view: UIView) -> String? {
        var owners: [NSObject] = []
        // App-defined ancestor views (cells, custom views) — nearest first.
        var v: UIView? = view.superview
        while let cur = v {
            if Bundle(for: type(of: cur)) == .main { owners.append(cur) }
            v = cur.superview
        }
        // Owning view controllers, via the responder chain.
        var r: UIResponder? = view
        while let resp = r {
            if let vc = resp as? UIViewController, Bundle(for: type(of: vc)) == .main {
                owners.append(vc)
            }
            r = resp.next
        }
        for owner in owners {
            if let name = storedPropertyName(on: owner, pointingTo: view) {
                return "\(String(describing: type(of: owner))).\(name)"
            }
        }
        return nil
    }

    /// Scan the owner's own class layers (app bundle only — never UIKit internals)
    /// for a stored object property/ivar whose value is `target`, and return its name.
    static func storedPropertyName(on owner: NSObject, pointingTo target: UIView) -> String? {
        // Pass 0 — Swift Mirror. Reflects Swift stored properties directly, so it
        // catches what the Obj-C runtime misses: `private`/`let`/non-@objc
        // programmatic views (e.g. `private let logoImageView = UIImageView()`),
        // as well as weak outlets. Walk superclass mirrors for inherited props.
        var mirror: Mirror? = Mirror(reflecting: owner)
        while let m = mirror {
            for child in m.children {
                if let label = child.label, (child.value as? UIView) === target {
                    return label
                }
            }
            mirror = m.superclassMirror
        }

        var cls: AnyClass? = type(of: owner)
        while let c = cls, Bundle(for: c) == Bundle.main {
            // Pass 1 — @objc stored object properties, read via KVC. KVC resolves
            // WEAK references correctly (object_getIvar does not), and almost every
            // @IBOutlet is `weak`, so this is the case that actually matters.
            var pCount: UInt32 = 0
            if let props = class_copyPropertyList(c, &pCount) {
                defer { free(props) }
                for i in 0..<Int(pCount) {
                    let name = String(cString: property_getName(props[i]))
                    guard let attrsC = property_getAttributes(props[i]) else { continue }
                    let attrs = String(cString: attrsC)
                    // Object type ("T@…") and ivar-backed (",V…") → a stored property.
                    // Skips scalars and computed props (no side effects on read).
                    guard attrs.hasPrefix("T@"), attrs.contains(",V") else { continue }
                    // Only the default getter (== property name); guard avoids any
                    // KVC "not compliant" exception and rare custom-getter accessors.
                    guard owner.responds(to: NSSelectorFromString(name)) else { continue }
                    if (owner.value(forKey: name) as AnyObject?) === target { return name }
                }
            }
            // Pass 2 — strong, non-@objc Swift stored properties (object_getIvar is
            // reliable for strong refs; weak ones were handled in pass 1).
            var iCount: UInt32 = 0
            if let ivars = class_copyIvarList(c, &iCount) {
                defer { free(ivars) }
                for i in 0..<Int(iCount) {
                    let ivar = ivars[i]
                    guard let enc = ivar_getTypeEncoding(ivar), enc.pointee == 64 else { continue }
                    if (object_getIvar(owner, ivar) as AnyObject?) === target,
                       let namePtr = ivar_getName(ivar) {
                        var name = String(cString: namePtr)
                        if name.hasPrefix("_") { name.removeFirst() }
                        return name
                    }
                }
            }
            cls = class_getSuperclass(c)
        }
        return nil
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let s = s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }

    // MARK: SwiftUI accessibility-tree identity

    /// A bounded SwiftUI unit the geometric leaf-walk lands on — a List/Form row's `CellHostingView`
    /// or a SwiftUI leaf-drawing view — as opposed to a whole-screen `_UIHostingView`. ONLY these get
    /// the accessibility-tree id lookup below, so inspecting a large container never borrows a child
    /// row's identifier.
    static func isSwiftUIHostedLeaf(_ view: UIView) -> Bool {
        let cls = String(describing: type(of: view))
        return cls.contains("CellHostingView")          // List / Form row (the reported case)
            || cls.hasPrefix("_UIGraphicsView")          // SwiftUI leaf drawing (text / shapes)
            || cls.contains("_UIHostingViewCell")        // collection-backed SwiftUI cell
            || cls.contains("PlatformViewHost")          // UIViewRepresentable leaf
    }

    /// SwiftUI applies `.accessibilityIdentifier` to a row's *accessibility element*, not to the
    /// backing `CellHostingView`'s own `accessibilityIdentifier` — so a tapped List/Form row inspects
    /// as a bare `CellHostingView<…>` with no id even though it IS instrumented (VoiceOver / XCUITest
    /// read it). Recover the id from the accessibility tree: this view's accessibility elements first
    /// (where a `.accessibilityElement(children: .combine)` row stores its id), then descendant views'
    /// own identifiers. Depth-bounded; callers restrict it to a bounded SwiftUI cell/leaf (see
    /// `isSwiftUIHostedLeaf`) so the id belongs to THIS element.
    /// Whether this view's `accessibilityIdentifier` was inherited from an
    /// ancestor. SwiftUI applies `.accessibilityIdentifier` to a whole subtree,
    /// so a descendant carries the island's id as its own property; an id an
    /// ancestor also has names the ANCESTOR. Mirrors
    /// `ScreenElementFinder.ownAccessibilityIdentifier`, inline here because
    /// `inspect` is not main-actor isolated.
    static func identifierIsInherited(_ view: UIView) -> Bool {
        guard let id = view.accessibilityIdentifier, !id.isEmpty else { return false }
        var ancestor = view.superview
        var hops = 0
        while let cur = ancestor, hops < 12 {
            if cur.accessibilityIdentifier == id { return true }
            ancestor = cur.superview
            hops += 1
        }
        return false
    }

    static func accessibilityIdInTree(_ view: UIView, maxDepth: Int = 6) -> String? {
        if let id = firstElementIdentifier(of: view) { return id }
        guard maxDepth > 0 else { return nil }
        for sub in view.subviews {
            if let id = nonEmpty(sub.accessibilityIdentifier) { return id }
            if let id = accessibilityIdInTree(sub, maxDepth: maxDepth - 1) { return id }
        }
        return nil
    }

    /// Read `accessibilityIdentifier` off any accessibility object. A plain
    /// `as? UIAccessibilityIdentification` cast only works when the class *declares*
    /// conformance — SwiftUI's private element classes (e.g. `AccessibilityNode`) can
    /// implement the getter without declaring the protocol, which makes the cast fail
    /// and read as nil even though an identifier is stored. So fall back to invoking
    /// the (public-selector) getter through the ObjC runtime when the object responds.
    static func objectAccessibilityIdentifier(_ obj: AnyObject) -> String? {
        if let idObj = obj as? UIAccessibilityIdentification, let id = nonEmpty(idObj.accessibilityIdentifier) {
            return id
        }
        let sel = NSSelectorFromString("accessibilityIdentifier")
        guard let nsObj = obj as? NSObject, nsObj.responds(to: sel) else { return nil }
        return nonEmpty(nsObj.perform(sel)?.takeUnretainedValue() as? String)
    }

    /// First non-empty `accessibilityIdentifier` among an object's accessibility elements — covering
    /// SwiftUI's two exposures: the `accessibilityElements` array, or the container protocol
    /// (`accessibilityElementCount()` / `accessibilityElement(at:)`).
    private static func firstElementIdentifier(of obj: NSObject) -> String? {
        if let els = obj.accessibilityElements {
            for el in els {
                if let id = objectAccessibilityIdentifier(el as AnyObject) { return id }
            }
        }
        let count = obj.accessibilityElementCount()
        if count > 0 && count != NSNotFound {
            for i in 0..<count {
                if let el = obj.accessibilityElement(at: i), let id = objectAccessibilityIdentifier(el as AnyObject) {
                    return id
                }
            }
        }
        return nil
    }

    /// The identifiers of the VoiceOver-visible accessibility elements in a hosting subtree, in tree
    /// order — nil for an element that has no identifier. This is the set the Audit tab should judge:
    /// SwiftUI Lists/Forms expose one combined element per row, and `.accessibilityHidden(true)`
    /// decoration is already absent from the tree. Depth- and size-bounded.
    static func accessibilityElementIdentifiers(in root: UIView, limit: Int = 300) -> [String?] {
        var out: [String?] = []
        func visit(_ obj: NSObject, depth: Int) {
            if out.count >= limit || depth > 60 { return }
            var children: [NSObject] = []
            if let els = obj.accessibilityElements as? [NSObject] {
                children = els
            } else {
                let n = obj.accessibilityElementCount()
                if n > 0 && n != NSNotFound {
                    for i in 0..<n { if let e = obj.accessibilityElement(at: i) as? NSObject { children.append(e) } }
                }
            }
            if !children.isEmpty {
                for c in children { visit(c, depth: depth + 1) }
                return
            }
            if obj.isAccessibilityElement {
                out.append(elementIdentifier(obj, window: root.window))
                return
            }
            if let v = obj as? UIView {
                for sub in v.subviews where !sub.isHidden && sub.alpha > 0.01 && sub.tag != ripulViewExplorerOverlayTag {
                    visit(sub, depth: depth + 1)
                }
            }
        }
        visit(root, depth: 0)
        return out
    }

    /// Identifier for one VoiceOver-visible element: its own id (declared conformance or
    /// runtime-read), else the `.uiKitIdentifier` stamp whose registered frame covers the
    /// element's on-screen centre. The spatial join is what names a combined SwiftUI row —
    /// its stamper is a background view the AX tree never exposes, so the frame is the
    /// only key connecting the element to its stamp.
    private static func elementIdentifier(_ obj: NSObject, window: UIWindow?) -> String? {
        if let id = objectAccessibilityIdentifier(obj) { return id }
        guard let window else { return nil }
        let screenFrame = obj.accessibilityFrame
        guard screenFrame.width > 0, screenFrame.height > 0 else { return nil }
        let windowRect = window.convert(screenFrame, from: window.screen.coordinateSpace)
        return UIKitIdentifierRegistry.shared.bestMatch(at: CGPoint(x: windowRect.midX, y: windowRect.midY))?.identifier
    }

    /// A compact, greppable one-paste reference for finding this element in source.
    func sourceReference() -> String {
        // Headline carries the identity inline so a control reads "class: UIButton [addSick.save]"
        // at a glance, not a bare class with the id buried further down.
        let idBadge = (accessibilityId?.isEmpty == false) ? " [\(accessibilityId!)]" : ""
        var lines = ["class: \(className)\(idBadge)", "sdk: \(ripulSDKVersion)"]
        // What a tap would actually drive, when that is NOT the selected
        // element. Printed second so it reads as a warning: you have selected
        // one thing and pressing will hit another.
        if let actionable = actionableSummary { lines.append("actionable: \(actionable)") }
        if let leaf = hitLeafClass { lines.append("tapped: \(leaf)") }   // actual view under the finger
        if let p = propertyRef { lines.append("property: \(p)") }
        if let selector = nativeLabelCapture?.selector { lines.append("themeText: \(selector.summary)") }
        else if let reason = nativeLabelCapture?.reason { lines.append("themeText: preview only — \(reason)") }
        if let c = container { lines.append("container: \(c)") }
        if let vc = owningViewController { lines.append("controller: \(vc)") }
        if let ctrl = enclosingControl { lines.append("control: \(ctrl)") }
        if let t = text { lines.append("text: \"\(t)\"") }
        if let img = imageName { lines.append("image: \(img)") }
        if let aid = accessibilityId, !aid.isEmpty {
            // Flag a borrowed id. SwiftUI stamps a whole island's descendants
            // with the island's identifier, so an id here may name the
            // CONTAINER rather than this element — worth seeing before writing
            // a macro selector against it.
            lines.append("a11yId: \(aid)\(identifierIsInherited ? "  (inherited from an ancestor)" : "")")
        }
        // Nested stamps under the same tap (front-to-back): a SwiftUI row and the
        // title/subtitle inside it — tap the smaller region to select a sub-element
        // directly; this line makes those ids discoverable without pixel-hunting.
        if registryStamps.count > 1 {
            lines.append("stamps: \(registryStamps.joined(separator: " > "))")
        }
        if let label = accessibilityLabel, !label.isEmpty { lines.append("a11yLabel: \(label)") }
        if let rid = restorationIdentifier { lines.append("restorationId: \(rid)") }
        if tag != 0 { lines.append("tag: \(tag)") }
        for a in controlActions { lines.append("action: \(a)") }
        if viewControllerChain.count > 1 {
            lines.append("vcChain: \(viewControllerChain.joined(separator: " ← "))")
        }
        if !appearanceLines.isEmpty {
            lines.append("appearance:")
            lines.append(contentsOf: appearanceLines.map { "  " + $0 })
        }
        // TEMP diagnostic: when a SwiftUI hosting cell/leaf resolves NO identifier, dump the raw
        // accessibility picture so we can see WHERE SwiftUI actually stores `.accessibilityIdentifier`
        // (its private AX tree is frequently not exposed to in-process UIKit APIs). Remove once the
        // resolution path is confirmed.
        if (accessibilityId ?? "").isEmpty && className.contains("Hosting") {
            lines.append(InspectedView.accessibilityProbe(for: view))
        }
        return lines.joined(separator: "\n")
    }

    /// Dump everything the in-process UIKit accessibility APIs expose for `view` and its subtree —
    /// so we can locate a SwiftUI `.accessibilityIdentifier` that isn't surfacing.
    static func accessibilityProbe(for view: UIView) -> String {
        var out = ["probe:"]
        out.append("  self isEl=\(view.isAccessibilityElement) aid=\(q(view.accessibilityIdentifier)) lbl=\(q(view.accessibilityLabel))")

        // accessibilityElements array
        if let els = view.accessibilityElements {
            out.append("  accessibilityElements=\(els.count)")
            for (i, e) in els.prefix(8).enumerated() {
                let aid = (e as? UIAccessibilityIdentification)?.accessibilityIdentifier
                let lbl = (e as? NSObject)?.accessibilityLabel
                out.append("    el[\(i)] \(type(of: e)) aid=\(q(aid)) lbl=\(q(lbl))")
                out.append("      \(axReadDiagnostics(e as AnyObject))")
            }
        } else {
            out.append("  accessibilityElements=nil")
        }

        // container protocol (SwiftUI often implements this instead of the array)
        let n = view.accessibilityElementCount()
        out.append("  elementCount=\(n)")
        if n > 0 && n != NSNotFound {
            for i in 0..<min(n, 8) {
                if let e = view.accessibilityElement(at: i) {
                    let aid = (e as? UIAccessibilityIdentification)?.accessibilityIdentifier
                    let lbl = (e as? NSObject)?.accessibilityLabel
                    out.append("    elAt[\(i)] \(type(of: e)) aid=\(q(aid)) lbl=\(q(lbl))")
                    out.append("      \(axReadDiagnostics(e as AnyObject))")
                }
            }
        }

        // descendant views/elements carrying ANY accessibilityIdentifier
        var found: [String] = []
        var viewCount = 0
        func walk(_ v: UIView, _ d: Int) {
            for s in v.subviews {
                viewCount += 1
                if found.count < 14 {
                    if let id = nonEmpty(s.accessibilityIdentifier) { found.append("\(type(of: s))=\(id)") }
                    if let els = s.accessibilityElements {
                        for e in els {
                            if let id = objectAccessibilityIdentifier(e as AnyObject) {
                                found.append("el·\(type(of: e))=\(id)")
                            }
                        }
                    }
                }
                if d < 10 { walk(s, d + 1) }
            }
        }
        walk(view, 0)
        out.append("  subtreeViews=\(viewCount) foundIds=[\(found.joined(separator: ", "))]")

        // superview chain identifiers
        var chain: [String] = []
        var p = view.superview; var hops = 0
        while let cur = p, hops < 8 {
            if let id = nonEmpty(cur.accessibilityIdentifier) { chain.append("\(type(of: cur))=\(id)") }
            p = cur.superview; hops += 1
        }
        out.append("  superIds=[\(chain.joined(separator: ", "))]")
        return out.joined(separator: "\n")
    }

    /// How an element's identifier is (or isn't) readable in-process: declared protocol
    /// conformance vs a runtime-only getter, the value the runtime read returns, and the
    /// superclass chain. A failed read then *names* the class + missing path instead of
    /// leaving "aid=nil" ambiguous (which previously conflated "no value" with "cast failed").
    private static func axReadDiagnostics(_ obj: AnyObject) -> String {
        let conforms = obj is UIAccessibilityIdentification
        let sel = NSSelectorFromString("accessibilityIdentifier")
        let responds = (obj as? NSObject)?.responds(to: sel) ?? false
        let runtime: String? = responds
            ? nonEmpty((obj as? NSObject)?.perform(sel)?.takeUnretainedValue() as? String)
            : nil
        var chain: [String] = []
        var cls: AnyClass? = object_getClass(obj)
        var hops = 0
        while let c = cls, hops < 4 {
            chain.append(NSStringFromClass(c))
            cls = class_getSuperclass(c)
            hops += 1
        }
        return "conforms=\(conforms) responds=\(responds) rt=\(q(runtime)) chain=\(chain.joined(separator: " < "))"
    }

    private static func q(_ s: String?) -> String { (s?.isEmpty == false) ? "\"\(s!)\"" : "nil" }
}

// MARK: - Tree Node

struct ViewTreeNode: Identifiable {
    let id = UUID()
    let view: UIView
    let label: String
    let depth: Int
    var children: [ViewTreeNode]

    static func build(from view: UIView, depth: Int = 0, maxDepth: Int = 12) -> ViewTreeNode {
        let label = Self.nodeLabel(view)
        let children: [ViewTreeNode]
        if depth < maxDepth {
            children = view.subviews.map { build(from: $0, depth: depth + 1, maxDepth: maxDepth) }
        } else {
            children = []
        }
        return ViewTreeNode(view: view, label: label, depth: depth, children: children)
    }

    static func nodeLabel(_ view: UIView) -> String {
        var s = String(describing: type(of: view))
        // Shorten SwiftUI hosting prefixes
        if s.hasPrefix("_") { s = String(s.dropFirst()) }
        if let regId = UIKitIdentifierRegistry.shared.identifier(for: view) {
            s += " [\(regId)]"
        } else if let aid = view.accessibilityIdentifier, !aid.isEmpty {
            s += " [\(aid)]"
        }
        return s
    }
}

// MARK: - Inspector Controller (UIKit)

/// Transparent UIView installed over the key window that captures all touches
/// and implements the virtual cursor + hit testing.
class ViewInspectorController: UIView {
    weak var session: InspectorSession?
    var capturesTouches = true {
        didSet {
            highlightLayer.isHidden = !capturesTouches
            actionableLayer.isHidden = !capturesTouches
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { capturesTouches && super.point(inside: point, with: event) }

    /// Markers on while the inspector is up, wherever it is mounted (`UIKitIdentifierStamps`):
    /// its first pick then finds them.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { UIKitIdentifierStamps.want() }
    }

    var onInspect: ((InspectedView) -> Void)?
    var onCursorMoved: ((CGPoint) -> Void)?
    var onDismiss: (() -> Void)?
    var onElementTap: ((RipulElementTap) -> Void)?
    /// The HOST window to hit-test when the explorer runs in its own overlay
    /// window (`RipulViewExplorer.present`). Nil for embedded mounts, where
    /// `self.window` IS the host window.
    var hostWindow: UIWindow?
    /// Fired after a single-tap actuation attempt with a one-line outcome
    /// ("via uicontrol", "via rowSelection", "not tappable") — the overlay
    /// shows it as a transient pill so a dead element reports itself instead
    /// of silently doing nothing.
    var onFireOutcome: ((String) -> Void)?

    /// A hardware pointer (mouse / trackpad) is driving the explorer.
    ///
    /// There is no useful "is a mouse attached?" API here: hover is delivered
    /// only for an indirect pointer, so the first hover event IS the detection,
    /// and a `.direct` touch is that answer changing back when the user puts the
    /// mouse down and uses a finger.
    ///
    /// It matters because hover re-picks on every cursor move. With a mouse the
    /// highlight chases the pointer and no element can be settled on — moving
    /// off it towards the HUD replaces it before it can be acted on. Pointer
    /// mode therefore selects ONE SHOT: the click that picks also pins, and the
    /// reticle in the identity lozenge arms the next pick.
    private(set) var pointerActive = false {
        didSet {
            guard pointerActive != oldValue else { return }
            session?.pointerActive = pointerActive
            // The finger path never needed arming, so a pin left behind by the
            // pointer would freeze it for no reason the user can see.
            if !pointerActive { session?.pinned = false }
        }
    }

    /// Appearance selects directly on tap release and moves the existing cursor
    /// relatively on drag. Neither gesture confirms a macro action or pins.
    var selectsAppearance = false {
        didSet {
            guard selectsAppearance != oldValue else { return }
            pendingPinToggle?.cancel()
            pendingPinToggle = nil
            lastTapTime = nil
            lastTapPosition = nil
            lastTouch = nil
            suppressNextPinToggle = false
        }
    }

    private let appearanceDragThreshold: CGFloat = 6
    private let cursorAccel: CGFloat = 1.4
    private var cursorPos: CGPoint
    private var lastTouch: CGPoint?

    // Highlight layer drawn around the selected view
    private let highlightLayer = CAShapeLayer()

    // Double-tap detection state
    /// The on-screen explorer, when one is up — the handle `explorer_probe`
    /// drives. Weak: the controller's lifetime is the overlay's.
    static weak var live: ViewInspectorController?
    /// The last resolution, kept so a probe can report exactly the readout a
    /// human would be looking at rather than a reconstruction of it.
    private var currentInfo: InspectedView?

    private var currentTarget: UIView?
    private weak var currentHighlightView: UIView?
    private var currentTokenAnchor: UIView?
    private var selectionLocalPoint = CGPoint.zero
    var nativeSelection: InspectorNativeSelection? {
        guard let info = currentInfo, let highlight = currentHighlightView else { return nil }
        return InspectorNativeSelection(info: info, highlight: highlight, localPoint: selectionLocalPoint)
    }
    var selectedPointInHost: CGPoint? {
        guard let highlight = currentHighlightView, let host = highlight.window else { return nil }
        return highlight.convert(selectionLocalPoint, to: host)
    }
    /// The current native selection as the payload host actions receive — a
    /// double-tap and a Design-mode shortcut hand over the same thing.
    var currentElementTap: RipulElementTap? {
        guard let element = currentTokenAnchor ?? currentTarget else { return nil }
        // The RETICULE, not the finger. The crosshair is a relative,
        // accelerated cursor (touchesMoved integrates the delta), so the touch
        // is wherever the hand happens to rest and has no relation to what is
        // being pointed at — it can be off the target entirely. `element` was
        // resolved from `cursorPos`, so the point reported alongside it has to
        // be `cursorPos` too or the payload describes two different places.
        //
        // In the HOST window's space: the explorer lives in its own overlay
        // window, and every consumer (macro recording, the actuation engine's
        // point path) resolves this against host views.
        return RipulElementTap(view: element,
                               targetView: currentTarget ?? element,
                               point: selectedPointInHost ?? cursorPos,
                               actionableView: currentActionable)
    }
    /// The engine's resolution for the current pick — ONE object that the
    /// readout, the teal outline AND the fire all consume, so the prediction
    /// cannot drift from the behaviour (the "two places encoding one policy"
    /// failure this file used to have its own copy of).
    private var currentResolution: ScreenActuationEngine.ResolvedTarget?
    /// What a tap will actually drive, when the engine can PROMISE it (a wired
    /// control, a focusable input, a live recognizer, a selectable row) —
    /// `currentResolution.promisedView`. Distinct from `currentTarget`, which
    /// is what is selected, outlined and themed.
    private var currentActionable: UIView?
    /// Second outline, drawn only when the actionable view differs from the
    /// selected one, so a divergence is visible on screen and not just in text.
    private let actionableLayer = CAShapeLayer()
    private var lastTapTime: TimeInterval?
    private var lastTapPosition: CGPoint?
    private let doubleTapInterval: TimeInterval = 0.45
    private let doubleTapDistance: CGFloat = 60
    /// The reticule's tap zone: the 28pt crosshair plus a thumb's slack.
    private let reticuleTapRadius: CGFloat = 24

    // A short tap pins after the double-tap window. Activation is an explicit
    // HUD action; double-tap still belongs to native theme/macro confirmation.
    private var touchDownTime: TimeInterval = 0
    private var touchMoved = false
    private var pendingPinToggle: DispatchWorkItem?
    private var suppressNextPinToggle = false
    private let pinDelay: TimeInterval = 0.46
    /// Where the reticule last picked a native element, in that host window's
    /// space. Down drills through this point, so Parent and Back — which
    /// reselect without moving the reticule — don't change what it reaches.
    private var lastPickPoint: CGPoint?
    private weak var lastPickWindow: UIWindow?
    private weak var lastHitLeaf: UIView?
    private let tapMaxDuration: TimeInterval = 0.3

    override init(frame: CGRect) {
        cursorPos = CGPoint(x: frame.width / 2, y: frame.height / 2)
        super.init(frame: frame)
        Self.live = self
        backgroundColor = .clear
        isMultipleTouchEnabled = false
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(pointerMoved(_:))))

        highlightLayer.fillColor = UIColor.systemPink.withAlphaComponent(0.12).cgColor
        highlightLayer.strokeColor = UIColor.systemPink.cgColor
        highlightLayer.lineWidth = 2
        layer.addSublayer(highlightLayer)
        // Dashed cyan, no fill: unmistakably a different statement from the
        // pink selection box. Only ever drawn when a tap would hit something
        // other than what is selected.
        actionableLayer.fillColor = UIColor.clear.cgColor
        actionableLayer.strokeColor = UIColor.systemTeal.cgColor
        actionableLayer.lineWidth = 2
        actionableLayer.lineDashPattern = [5, 3]
        layer.addSublayer(actionableLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func pointerMoved(_ gesture: UIHoverGestureRecognizer) {
        guard gesture.state == .changed || gesture.state == .began else { return }
        pointerActive = true
        // Shift held: hover keeps previewing through the pin so the next
        // shift-click can be aimed. Released: the pin holds again.
        session?.setExtending(gesture.modifierFlags.contains(.shift))
        cursorPos = gesture.location(in: self)
        onCursorMoved?(cursorPos)
        // The reticle follows the physical cursor even once the selection is
        // locked — it is where the mouse is, not what is selected. `pickAt`
        // itself is the thing that stops while pinned.
        pickAt(cursorPos, isContinuousDrag: gesture.state == .changed)
    }

    /// One-shot pointer selection: the click that picked an element also pins
    /// it, so the hover that follows the mouse away cannot replace the element
    /// before it can be read, copied or attached. Armed again from the reticle
    /// in the identity lozenge (`InspectorIdentityLozenge`).
    private func lockPointerSelection() {
        guard pointerActive, session?.pinned != true else { return }
        // A short tap also schedules a delayed pin TOGGLE; left alone it would
        // undo this lock a fraction of a second after the click that made it.
        pendingPinToggle?.cancel()
        pendingPinToggle = nil
        session?.lockWhenPickSettles()
    }

    /// Shift-click at a point in the explorer's own coordinates: put the
    /// element there in the basket under the identity lozenge (or take it out
    /// again) and keep the selection locked. Unlike `lockPointerSelection` this
    /// runs while already pinned, which is the normal state between
    /// shift-clicks; `extending` is set first so the pick goes through the pin.
    ///
    /// BOTH touch paths land here. The reticle path passes the cursor; the
    /// Appearance path — the DEFAULT tab, which selects on release at the click
    /// location — passes that location. The first cut only handled the reticle
    /// path, so on a freshly opened Inspector a shift-click did nothing at all.
    func collectPointerSelection(at point: CGPoint) {
        pendingPinToggle?.cancel()
        pendingPinToggle = nil
        session?.setExtending(true)
        cursorPos = CGPoint(x: max(0, min(bounds.width - 1, point.x)),
                            y: max(0, min(bounds.height - 1, point.y)))
        onCursorMoved?(cursorPos)
        pickAt(cursorPos)
        session?.lockWhenPickSettles(collecting: true)
    }

    private static func shiftHeld(_ event: UIEvent?) -> Bool {
        event?.modifierFlags.contains(.shift) == true
    }

    /// Double-tap ON the reticule: toggle the highlighted element in the
    /// basket under the identity lozenge. Touch's counterpart to shift-click,
    /// which needs a modifier key a phone does not have. The selection itself
    /// is left alone: no pin change, no element tap, no re-pick.
    func collectFromReticule() {
        guard session?.hasSelection == true else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        session?.collectCurrent()
    }

    func reticuleContains(_ point: CGPoint) -> Bool {
        hypot(point.x - cursorPos.x, point.y - cursorPos.y) <= reticuleTapRadius
    }

    /// Re-pick under the cursor where it already is, without waiting for the
    /// pointer to move. Arming has to show its effect immediately.
    func repickAtCursor() { pickAt(cursorPos) }

    func resetCursor() {
        cursorPos = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
        onCursorMoved?(cursorPos)
    }

    // MARK: Touch handling

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        let loc = t.location(in: self)
        NSLog("[RipulViewExplorer] touchesBegan loc=(%.1f, %.1f) lastTapTime=%.3f timestamp=%.3f type=%ld shift=%d appearance=%d",
              loc.x, loc.y, lastTapTime ?? -1, t.timestamp, t.type.rawValue, Self.shiftHeld(event) ? 1 : 0, selectsAppearance ? 1 : 0)

        // A click and a finger tap arrive down the same path; only the touch
        // type tells them apart, and only one of them wants one-shot selection.
        switch t.type {
        case .indirectPointer: pointerActive = true
        case .direct: pointerActive = false
        default: break
        }

        if selectsAppearance {
            // Wait to distinguish a tap from a drag. Moving the cursor now
            // would put it under the finger before precision dragging starts.
            lastTouch = loc
            touchDownTime = t.timestamp
            touchMoved = false
            return
        }

        // A shift-click with a pointer collects instead of selecting. It never
        // counts towards a double-tap: two quick shift-clicks on one element
        // toggle it in and out of the basket, they do not fire the element.
        if pointerActive, Self.shiftHeld(event) {
            lastTapTime = nil
            lastTapPosition = nil
            lastTouch = loc
            touchDownTime = t.timestamp
            touchMoved = false
            collectPointerSelection(at: cursorPos)
            return
        }

        // Detect a double-tap on the currently highlighted element and hand it to
        // the host app as an abstract element tap. The payload's `view` is the
        // token-anchor (the .uiKitIdentifier stamp) when one resolved, so the host
        // reads the same element the Edit tab does; `targetView` is the raw pick.
        let firstTap = lastTapPosition
        if isDoubleTap(at: loc, time: t.timestamp) {
            lastTapTime = nil
            lastTapPosition = nil
            // The first tap of the pair scheduled a single-tap fire — cancel it
            // (this is a double-tap) and don't let this tap's end schedule another.
            pendingPinToggle?.cancel()
            pendingPinToggle = nil
            suppressNextPinToggle = true
            // Both taps on the reticule: collect. Anywhere else the pair keeps
            // its job below — macro step confirmation, the host's element tap.
            if reticuleContains(loc), firstTap.map(reticuleContains) ?? true {
                collectFromReticule()
                return
            }
            if let tap = currentElementTap {
                NSLog("[RipulViewExplorer] element tap anchor=%@ target=%@ action=%d",
                      String(describing: type(of: tap.view)),
                      String(describing: type(of: tap.targetView)), onElementTap != nil)
                UISelectionFeedbackGenerator().selectionChanged()
                onElementTap?(tap)
            }
            return
        }

        lastTapTime = t.timestamp
        lastTapPosition = loc
        lastTouch = loc
        touchDownTime = t.timestamp
        touchMoved = false
        pickAt(cursorPos)
        // On mouse-DOWN, not up: the pick that matters is the one under the
        // cursor at the moment of the click, and locking here means the
        // highlight visibly freezes as the button goes down.
        lockPointerSelection()
    }

    /// Two quick taps near each other count as a double-tap on the highlighted element.
    private func isDoubleTap(at loc: CGPoint, time: TimeInterval) -> Bool {
        guard let lastTime = lastTapTime, let lastPos = lastTapPosition else {
            NSLog("[RipulViewExplorer] isDoubleTap false: no prior tap")
            return false
        }
        let dt = time - lastTime
        let dist = hypot(loc.x - lastPos.x, loc.y - lastPos.y)
        let ok = dt <= doubleTapInterval && dist <= doubleTapDistance
        NSLog("[RipulViewExplorer] isDoubleTap dt=%.3f dist=%.1f ok=%d", dt, dist, ok)
        return ok
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, let last = lastTouch else { return }
        let loc = t.location(in: self)
        if selectsAppearance {
            updateAppearanceDrag(at: loc)
            return
        }
        touchMoved = true
        moveCursor(from: last, to: loc)
    }

    private func updateAppearanceDrag(at location: CGPoint) {
        guard let last = lastTouch else { return }
        // Until the threshold is crossed, lastTouch remains the touch-down
        // point so tiny movements accumulate without turning tap jitter into a drag.
        guard touchMoved || hypot(location.x - last.x, location.y - last.y) >= appearanceDragThreshold else { return }
        touchMoved = true
        session?.pinned = false
        moveCursor(from: last, to: location)
    }

    private func moveCursor(from last: CGPoint, to loc: CGPoint) {
        let dx = (loc.x - last.x) * cursorAccel
        let dy = (loc.y - last.y) * cursorAccel
        lastTouch = loc

        cursorPos.x = max(0, min(bounds.width - 1, cursorPos.x + dx))
        cursorPos.y = max(0, min(bounds.height - 1, cursorPos.y + dy))
        onCursorMoved?(cursorPos)
        pickAt(cursorPos, isContinuousDrag: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { lastTouch = nil }
        guard let t = touches.first else { return }
        if selectsAppearance {
            guard lastTouch != nil else { return }
            let loc = t.location(in: self)
            updateAppearanceDrag(at: loc)
            let tapped = !touchMoved && t.timestamp - touchDownTime < tapMaxDuration
            // Appearance selects on release, so its shift-click lands here:
            // collect the element under the click and keep the pin.
            if tapped, pointerActive, Self.shiftHeld(event) {
                collectPointerSelection(at: loc)
                return
            }
            if tapped {
                // Appearance parks the reticule under every tap, so a double-tap
                // is two taps on one spot: the first selected, the second
                // collects what it selected.
                if isDoubleTap(at: loc, time: t.timestamp), reticuleContains(loc) {
                    lastTapTime = nil
                    lastTapPosition = nil
                    collectFromReticule()
                    return
                }
                lastTapTime = t.timestamp
                lastTapPosition = loc
                session?.pinned = false
                cursorPos = loc
                onCursorMoved?(cursorPos)
                pickAt(cursorPos)
            }
            // Unconditional: a drag-release in Edit unpinned on the way through
            // (`updateAppearanceDrag`), so it has to end locked as well or a
            // click-drag would silently leave the pointer re-armed.
            lockPointerSelection()
            return
        }

        // A tap that completed a double-tap shouldn't ALSO fire the element.
        if suppressNextPinToggle {
            suppressNextPinToggle = false
            return
        }

        // Pin after a short tap. A second tap cancels this so recording/theme
        // confirmation does not also change the pin.
        guard !touchMoved,
              t.timestamp - touchDownTime < tapMaxDuration,
              session != nil else { return }
        // Pointer mode pinned on mouse-down. Toggling here would UNPIN the
        // element a fraction of a second after the click that selected it —
        // which is the whole bug one-shot selection exists to fix.
        guard !pointerActive else { return }
        pendingPinToggle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.session?.pinned.toggle() }
        pendingPinToggle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + pinDelay, execute: work)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        lastTouch = nil
        pendingPinToggle?.cancel()
        pendingPinToggle = nil
        suppressNextPinToggle = false
    }

    /// Move the reticule to a point in HOST-WINDOW coordinates — the same space
    /// `inspect_screen` reports frames in — re-resolve, and report exactly what
    /// a human at the crosshair would be looking at. `fire` presses afterwards
    /// through the identical path a tap takes.
    ///
    /// This exists because every diagnosis today has gone through a human
    /// reading a readout off a phone and retyping it. The reticule is a
    /// relative accelerated cursor with no absolute addressing, so it could not
    /// be driven from a tool, so the one path that actually fails — resolution
    /// by POINT — was the one path neither of us could test directly.
    func probe(atWindowPoint windowPoint: CGPoint, fire: Bool) -> [String: Any] {
        let local = (hostWindow ?? window).map { convert(windowPoint, from: $0) } ?? windowPoint
        cursorPos = CGPoint(x: max(0, min(bounds.width - 1, local.x)),
                            y: max(0, min(bounds.height - 1, local.y)))
        onCursorMoved?(cursorPos)
        pickAt(cursorPos)

        var result = selectionSnapshot()
        if fire {
            if let outcome = fireNow() {
                result["fired"] = ["via": outcome.via as Any,
                                   "activated": outcome.activatedLabel as Any,
                                   "activatedId": outcome.activatedIdentifier as Any,
                                   "success": outcome.success,
                                   "trace": outcome.trace]
            } else {
                result["fired"] = ["success": false,
                                   "error": "nothing resolved under the reticule to press"]
            }
        }
        return result
    }

    /// Read exactly the selection already shown by the explorer. Do not call
    /// pickAt here: a re-hit-test could replace the user's selection after the
    /// host changes, and even a same-point probe emits cursor/inspection events.
    func selectionSnapshot() -> [String: Any] {
        let host = hostWindow ?? window
        let windowPoint = host.map { convert(cursorPos, to: $0) } ?? cursorPos
        var result: [String: Any] = [
            "success": true,
            "isOpen": true,
            "hasSelection": false,
            "reticule": ["x": Double(windowPoint.x), "y": Double(windowPoint.y)],
            "readout": "",
            "collected": session?.collected.map(\.identity) ?? [],
        ]
        if let web = session?.web, let view = session?.webView,
           let window = view.window, RipulViewExplorer.canInspect(window) {
            let sx = view.bounds.width / web.viewport.width, sy = sx
            let rect = CGRect(x: (web.rect.x - web.viewport.offsetLeft) * sx,
                y: (web.rect.y - web.viewport.offsetTop) * sy, width: web.rect.width * sx, height: web.rect.height * sy)
            let frame = view.convert(rect, to: host)
            result["hasSelection"] = true
            result["surface"] = "web"
            result["readout"] = web.reference
            result["element"] = ["id": web.identifier, "class": web.tag, "text": web.text, "role": web.role]
            result["highlightFrame"] = ["x": frame.minX, "y": frame.minY, "w": frame.width, "h": frame.height]
            return result
        }
        // Failed picks clear the resolution. Removed/hidden views are no longer
        // a live selection; never report their retained readout as current.
        guard let info = currentInfo, let target = currentTarget,
              currentResolution != nil, highlightLayer.path != nil,
              let host, RipulViewExplorer.canInspect(host), target.window === host else { return result }
        var ancestor: UIView? = target
        while let view = ancestor {
            guard !view.isHidden, view.alpha > 0.01 else { return result }
            ancestor = view.superview
        }

        func describe(_ v: UIView?) -> [String: Any]? {
            guard let v else { return nil }
            let f = v.convert(v.bounds, to: host)
            var d: [String: Any] = ["class": String(describing: type(of: v)),
                                    "frame": ["x": Double(f.minX), "y": Double(f.minY),
                                              "w": Double(f.width), "h": Double(f.height)]]
            if let id = ScreenElementFinder.identifier(of: v) { d["id"] = id }
            if let text = ScreenElementFinder.contentText(of: v), !text.isEmpty { d["text"] = text }
            if let label = v.accessibilityLabel, !label.isEmpty { d["label"] = label }
            if let role = ScreenElementFinder.role(of: v) { d["role"] = role }
            return d
        }

        result["hasSelection"] = true
        // Preserve the exact Copy readout, including the SwiftUI identity that
        // may come from a spatial stamp rather than the raw target UIView.
        result["readout"] = info.sourceReference()
        result["outline"] = currentActionable == nil ? "grey (nothing here responds to a tap)" : "pink"
        if var element = describe(target) {
            if let id = info.accessibilityId { element["id"] = id }
            if element["text"] == nil, let text = info.text, !text.isEmpty { element["text"] = text }
            if element["label"] == nil, let label = info.accessibilityLabel, !label.isEmpty { element["label"] = label }
            if let vc = info.owningViewController { element["vc"] = vc }
            if let outlet = info.propertyRef { element["ibOutlet"] = outlet }
            result["element"] = element
        }
        if let path = highlightLayer.path {
            let f = convert(path.boundingBoxOfPath, to: host)
            result["highlightFrame"] = ["x": Double(f.minX), "y": Double(f.minY),
                                        "w": Double(f.width), "h": Double(f.height)]
        }
        if let a = describe(currentActionable) { result["actionable"] = a }
        result["diverges"] = currentActionable != nil && currentActionable !== currentTarget
        // The resolve stage's own account — candidate count, how many are
        // try-and-see, and whether the POINT (rather than identity) chose the
        // outcome. `pointMattered` is what decides anchor recording, so the
        // conformance sweep can assert it directly.
        if let r = currentResolution {
            result["candidates"] = r.candidates.count
            result["untested"] = r.candidates.filter { !$0.promised }.count
            result["pointMattered"] = r.pointMattered
        }

        return result
    }

    /// Read the selected identity and its current bounds without hit-testing or firing.
    /// Keep the highlight view as well as the target: a SwiftUI stamp can bound
    /// a much smaller element than the hosting view that supplies its identity.
    func composerSelection() -> ComposerElementSelection? {
        guard let overlay = window, !overlay.isHidden, !isHidden,
              let host = hostWindow ?? window, RipulViewExplorer.canInspect(host), let target = currentTarget,
              let highlighted = currentHighlightView, let info = currentInfo,
              currentResolution != nil, highlightLayer.path != nil,
              target.window === host, highlighted.window === host else { return nil }
        var frame = highlighted.convert(highlighted.bounds, to: host).intersection(host.bounds)
        for start in [target, highlighted] {
            var ancestor: UIView? = start
            while let view = ancestor {
                guard !view.isHidden, view.alpha > 0.01 else { return nil }
                if view.clipsToBounds { frame = frame.intersection(view.convert(view.bounds, to: host)) }
                ancestor = view.superview
            }
        }
        guard !frame.isNull, !frame.isEmpty else { return nil }
        return ComposerElementSelection(view: target, highlightView: highlighted, window: host,
            frame: frame, identifier: info.accessibilityId, className: info.className,
            controller: info.owningViewController, property: info.propertyRef)
    }

    /// The fire itself, callable without a touch so the reticule can be driven
    /// programmatically (`explorer_probe`). Everything a human tap does happens
    /// here — same re-pick, same target choice, same ladder, same pill — so a
    /// tool-driven test exercises the real path rather than a replica of it.
    /// Testing a replica is how several of today's "fixed" claims were wrong.
    @discardableResult
    func fireNow() -> ScreenActuationEngine.TapOutcome? {
        // Re-resolve FIRST. The stored target is whatever was under the
        // crosshair when the pick last ran, and the pick only runs when the
        // reticule MOVES — so anything that changes the app's layout without a
        // reticule move leaves it stale. Focusing a text field does exactly
        // that: the keyboard raises, the panel reflows, the keyboard dismisses
        // and it reflows back, all while the crosshair sits still. The next
        // fire then pressed an element resolved against a layout that no longer
        // existed, which is why a second tap on the notes field closed the
        // panel instead of entering it. Press what is under the cursor NOW.
        if session?.pinned != true { pickAt(cursorPos) }
        // Fire the SAME `ResolvedTarget` the pick just computed and the
        // readout just described. The readout is a promise the actuator keeps
        // by construction — there is no second resolution to drift from the
        // first, and no coordinate crosses this line: the reticule point was
        // consumed inside `resolveTap`, during the pick.
        guard let resolution = currentResolution, let host = resolution.target.window,
              RipulViewExplorer.canInspect(host) else { return nil }
        let element = resolution.promisedView ?? resolution.target
        UISelectionFeedbackGenerator().selectionChanged()
        let frameInSelf = element.convert(element.bounds, to: self)
        let outcome = ScreenActuationEngine.actuate(resolution)
        NSLog("[RipulViewExplorer] single-tap fire via=%@ trace=%@", outcome.via ?? "none", outcome.trace)
        let headline = outcome.via.map { "via \($0)" } ?? "not tappable"
        onFireOutcome?("\(headline)  [\(outcome.trace)]")
        flashFireOutcome(at: frameInSelf, success: outcome.success)
        // The screen may navigate/re-render — re-pick shortly after so the
        // highlight reflects the new reality.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            self.pickAt(self.cursorPos)
        }
        return outcome
    }

    /// Two quick border pulses around the frame the fire actuated — the
    /// unmissable version of the outcome pill.
    private func flashFireOutcome(at frame: CGRect, success: Bool) {
        let pulse = CAShapeLayer()
        pulse.fillColor = UIColor.clear.cgColor
        pulse.strokeColor = (success ? UIColor.systemPink : UIColor.systemRed).cgColor
        pulse.lineWidth = 3
        pulse.path = UIBezierPath(roundedRect: frame.insetBy(dx: -2, dy: -2), cornerRadius: 8).cgPath
        layer.addSublayer(pulse)
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1
        anim.toValue = 0
        anim.duration = 0.25
        anim.autoreverses = true
        anim.repeatCount = 2
        anim.isRemovedOnCompletion = true
        pulse.add(anim, forKey: "pulse")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { pulse.removeFromSuperlayer() }
    }

    // MARK: Hit testing

    /// Discard any selection retained from a now-excluded window, including a
    /// pin. Host selections survive assistant expansion and minimization.
    func discardSelection(in unavailableWindow: UIWindow) {
        guard hostWindow === unavailableWindow || currentTarget?.window === unavailableWindow
                || session?.webView?.window === unavailableWindow else { return }
        pendingPinToggle?.cancel()
        pendingPinToggle = nil
        currentTarget = nil; currentHighlightView = nil; currentTokenAnchor = nil
        currentInfo = nil; currentResolution = nil; currentActionable = nil
        lastHitLeaf = nil
        highlightLayer.path = nil; actionableLayer.path = nil
        session?.pinned = false
        session?.invalidate()
        hostWindow = RipulChrome.appWindow(in: unavailableWindow.windowScene)
    }

    func selectNativeView(_ view: UIView, remembering: Bool = true) {
        let info = InspectedView.inspect(view)
        restoreNativeSelection(InspectorNativeSelection(info: info, highlight: view,
            localPoint: CGPoint(x: view.bounds.midX, y: view.bounds.midY)), remembering: remembering)
    }

    func restoreNativeSelection(_ selection: InspectorNativeSelection, remembering: Bool) {
        let view = selection.info.view, highlight = selection.highlight
        guard let host = view.window, RipulViewExplorer.canInspect(host),
              highlight.window === host, !view.isHidden, !highlight.isHidden else { session?.invalidate(); return }
        hostWindow = host
        let info = InspectedView.inspect(view, resolvedIdentifier: selection.info.accessibilityId,
            registryMatchView: selection.info.tokenAnchorView)
        lastHitLeaf = nil
        currentTarget = view; currentHighlightView = highlight; currentTokenAnchor = info.tokenAnchorView; currentInfo = info
        selectionLocalPoint = selection.localPoint
        currentResolution = ScreenActuationEngine.resolveTap(on: view, matchId: info.accessibilityId,
            matchText: info.text, at: selectedPointInHost)
        currentActionable = currentResolution?.promisedView
        let frame = highlight.convert(highlight.bounds, to: self)
        highlightLayer.path = UIBezierPath(rect: frame).cgPath; actionableLayer.path = nil
        session?.selectNative(info, remembering: remembering)
        onInspect?(info)
    }

    /// Select the next layer BEHIND the current one under the reticule,
    /// wrapping to the front — the way to reach an element that others cover
    /// completely, which no amount of reticule movement can pick. A plain walk:
    /// every layer at the point is one step, parents and same-size wrappers
    /// included, so nothing painted there is unreachable.
    func drillDown() {
        guard let current = currentTarget, let host = current.window, RipulViewExplorer.canInspect(host),
              let point = lastPickWindow === host ? lastPickPoint : selectedPointInHost else { return }
        let stack = layers(at: point, in: host)
        let index = stack.firstIndex { $0 === current }
            ?? currentHighlightView.flatMap { highlight in stack.firstIndex { $0 === highlight } }
        guard !stack.isEmpty else { return }
        let next = stack[((index ?? -1) + 1) % stack.count]
        guard next !== current else { return }
        let registry = UIKitIdentifierRegistry.shared
        let info = InspectedView.inspect(next, registryMatchView: registry.identifier(for: next) != nil ? next : nil)
        lastPickPoint = point; lastPickWindow = host
        restoreNativeSelection(InspectorNativeSelection(info: info, highlight: next,
            localPoint: next.convert(point, from: host)), remembering: true)
    }

    /// Every view under `windowPoint`, front to back: painter's order reversed,
    /// so subviews precede their parent and later siblings precede earlier
    /// ones. Covered and transparent views are included — that is the point.
    /// Only views that are not drawn at all (hidden) and the inspector's own
    /// are left out; zero-area scaffolding is walked through, never listed.
    private func layers(at windowPoint: CGPoint, in window: UIWindow) -> [UIView] {
        var painted: [UIView] = []
        func walk(_ v: UIView) {
            for sub in v.subviews {
                guard !sub.isHidden, !isInspectorOwnView(sub) else { continue }
                let contains = sub.bounds.contains(sub.convert(windowPoint, from: window))
                guard contains || sub.bounds.width < 1 || sub.bounds.height < 1 else { continue }
                if contains { painted.append(sub) }
                walk(sub)
            }
        }
        walk(window)
        return painted.reversed()
    }

    func activateSelection() {
        guard let target = currentTarget, let host = target.window,
              RipulViewExplorer.canInspect(host) else { session?.invalidate(); return }
        // Explicit activation addresses the retained selection, including tree
        // navigation and pinned elements, rather than a fresh point hit.
        let resolution = ScreenActuationEngine.resolveTap(on: target,
            matchId: currentInfo?.accessibilityId, matchText: currentInfo?.text,
            at: selectedPointInHost)
        let outcome = ScreenActuationEngine.actuate(resolution)
        onFireOutcome?(outcome.via.map { "via " + $0 } ?? "Not tappable")
    }

    private func pickAt(_ point: CGPoint, isContinuousDrag: Bool = false) {
        guard session?.pinned != true || session?.extending == true, session?.interacting != true else { return }
        // Pick against the HOST window when the explorer runs in its own
        // overlay window (self.window is the overlay, not the host); for
        // embedded mounts, self.window IS the host window.
        let previousWindow = hostWindow ?? self.window
        let initialWindow = previousWindow.flatMap { RipulViewExplorer.canInspect($0) ? $0 : nil }
            ?? RipulChrome.appWindow(in: previousWindow?.windowScene)
        guard var window = initialWindow, RipulViewExplorer.canInspect(window) else {
            highlightLayer.path = nil
            currentResolution = nil
            currentActionable = nil
            return
        }
        var windowPoint = convert(point, to: window)

        // Probe what's under the cursor. We must make the ENTIRE inspector overlay
        // transparent to hitTest, not just the touch layer: a launcher-presented
        // overlay's full-screen UIHostingController view has default user
        // interaction, so it claims the probe and hitTest never reaches the app.
        // Disabling the tagged overlay root lets hitTest resolve through every
        // passthrough layer — ours AND the system floating tab-bar host
        // (FloatingBarHostingView) — to the real top-most app view at the point.
        let overlayRoot = inspectorOverlayRoot()
        let savedRootInteraction = overlayRoot?.isUserInteractionEnabled ?? true
        isUserInteractionEnabled = false
        isHidden = true
        overlayRoot?.isUserInteractionEnabled = false
        var hit = window.hitTest(windowPoint, with: nil)
        // The host screen and the embedded agent may occupy different windows.
        // Follow host content across windows, always excluding the assistant
        // whether it is expanded, minimized or retaining a hidden console.
        if let scene = window.windowScene {
            let candidates = scene.windows.filter {
                RipulViewExplorer.canInspect($0)
                    && ($0.windowLevel == .normal || $0 is RipulChromeWindow)
            }.sorted { $0.windowLevel.rawValue > $1.windowLevel.rawValue }
            for candidate in candidates {
                let candidatePoint = convert(point, to: candidate)
                if let candidateHit = candidate.hitTest(candidatePoint, with: nil),
                   candidateHit !== candidate, !isInspectorOwnView(candidateHit) {
                    window = candidate; windowPoint = candidatePoint; hit = candidateHit
                    break
                }
            }
        }
        hostWindow = window
        lastPickPoint = windowPoint; lastPickWindow = window
        overlayRoot?.isUserInteractionEnabled = savedRootInteraction
        isHidden = false
        isUserInteractionEnabled = true

        // Belt-and-suspenders: if hitTest still gave nothing usable (or our own
        // overlay), fall back to a geometric walk of the window that ignores
        // interactivity and excludes our overlay subtree.
        if hit == nil || hit === self.window || isInspectorOwnView(hit!) {
            hit = deepestView(in: window, at: windowPoint)
        }

        guard let hitView = hit, !isInspectorOwnView(hitView) else {
            highlightLayer.path = nil
            // A failed pick must not leave a STALE resolution for the next
            // fire — nil here makes fireNow refuse instead of pressing
            // whatever the previous pick resolved.
            currentResolution = nil
            currentActionable = nil
            return
        }

        // `hitTest` only returns user-interaction-enabled views, so on a UIKit
        // screen it lands on the nearest interactive container (cell, button,
        // scroll view) and skips the labels / image views / decorative subviews
        // that make up most of the UI. Refine downward through the hit view's own
        // subtree — a geometric walk that ignores `isUserInteractionEnabled` (and
        // our own overlay) — to reach the deepest leaf under the cursor.
        let leaf = deepestDescendant(of: hitView, at: windowPoint)
        var ancestor: UIView? = leaf
        while let candidate = ancestor {
            if let webView = candidate as? WKWebView, let session {
                currentTarget = nil; currentHighlightView = nil; currentTokenAnchor = nil
                currentInfo = nil; currentResolution = nil; currentActionable = nil
                lastHitLeaf = nil
                highlightLayer.path = nil; actionableLayer.path = nil
                session.pickWeb(webView, at: convert(point, to: webView))
                return
            }
            ancestor = candidate.superview
        }

        // Promote a decorative leaf to its enclosing control: a tap on a button's gradient image or
        // its title label should inspect the BUTTON (headline "UIButton [addSick.save]"), not the
        // internal UIImageView/UIButtonLabel. Standalone labels — not inside a control — stay
        // themselves. `hitLeaf` records what was actually under the finger.
        var target = controlToInspect(for: leaf)

        // Spatial lookup: ALL .uiKitIdentifier() stamps at this point, tightest first —
        // the first resolves the identity, the rest are surfaced as `stamps:` so nested
        // sub-element ids are discoverable from one tap.
        let stampMatches = UIKitIdentifierRegistry.shared.matches(at: windowPoint, in: window)
        let match = stampMatches.first

        // hitTest can resolve into a DIFFERENT branch than what is visually on
        // top. SwiftUI hosting content routinely declines a probe hit-test — its
        // interactive platform views sit under zero-size layout containers — so
        // hitTest falls THROUGH the control and lands on the legacy UIKit view
        // behind it. On WAC's add-record screen that reported "class: UIStackView"
        // for a glass time field, and the fire ladder then had a UIStackView to
        // press, which is nothing: "not tappable" on a control that works fine
        // under a real finger.
        //
        // The stamp covering this point is already what we HIGHLIGHT, so when the
        // two disagree and the stamp is genuinely in front, the stamp wins. Its
        // enclosing hosting view is the reported element: `_UIHostingView<Foo>`
        // names the SwiftUI type, which is what someone needs to find it in source.
        if let stamped = match?.view,
           !stamped.isDescendant(of: target), !target.isDescendant(of: stamped),
           UIKitIdentifierRegistry.isInFront(stamped, of: target) {
            target = hostingAncestor(of: stamped) ?? stamped
        }
        // Last resort: the pick resolved something that cannot be pressed, but an
        // actuatable view sits under the cursor in a branch the refinement never
        // reached. That is the standing shape of the SwiftUI problem — the probe
        // hit-test stops at anonymous scaffolding — and it is why the notes field
        // reported a 360×93 container instead of the `UITextView` inside it.
        // Guarded on the target being unactuatable so a correct pick is never
        // second-guessed, and scoped to actuatable views so a full-screen
        // passthrough layer can't win on area.
        // TWO answers, not one compromise. `target` stays the closest ELEMENT —
        // interactivity irrelevant — because that is what the theme tools
        // select and what the outline and identity describe. Alongside it sits
        // the ACTIONABLE answer — and that answer is now the ENGINE's own
        // resolution, not a parallel computation of it. The readout, the teal
        // box and the fire all read this one `ResolvedTarget`, so what the
        // explorer promises is by construction what `actuate` will try.
        //
        // Every fix from 0.7.42 to 0.7.44 was one value being pulled between
        // two masters; the 0.7.5x arc was the explorer and the engine encoding
        // the actionability policy twice and disagreeing. One fact, one place.
        let resolution = ScreenActuationEngine.resolveTap(
            on: target,
            matchId: ScreenElementFinder.identifier(of: target),
            matchText: ScreenElementFinder.singleElementMatchText(of: target),
            at: windowPoint)
        currentResolution = resolution
        currentActionable = resolution.promisedView

        currentTarget = target
        let hitLeaf = (target !== leaf) ? leaf : nil

        // Outline what was SELECTED, not the stamp that helped resolve it. The
        // stamp is frequently a whole panel (`addShift.notes.panel` is 360×93
        // around a 284×44 field), so preferring it drew the box round the
        // container while the readout named the field — the reticule and the
        // text disagreeing about which element you had. Whatever is named,
        // outlined and pressed must be one element or none of them can be
        // trusted. The stamp keeps its real job: `tokenAnchorView`, which is
        // what the Design-token section reads.
        //
        // Which of the two is the truer box depends on the element, and BOTH
        // shapes occur in one panel:
        //   notes field  — target `NotesUITextView` 284×44 beats the only
        //                  stamps present, `notes.panel` 360×93 (an ancestor).
        //   attach button — stamp 44×44 beats the SwiftUI scaffolding the pick
        //                  resolves to, an `_UIInheritedView` spanning 336×44.
        // Preferring either one unconditionally is wrong for the other, so take
        // the TIGHTER. Both already contain the cursor — `matches(at:)`
        // guarantees it for the stamp — so the smaller is simply the more
        // precise statement of the same element.
        let highlightView: UIView = {
            guard let stamped = match?.view else { return target }
            let stampArea = stamped.bounds.width * stamped.bounds.height
            let targetArea = target.bounds.width * target.bounds.height
            return (stampArea > 0 && stampArea < targetArea) ? stamped : target
        }()
        currentHighlightView = highlightView
        selectionLocalPoint = convert(point, to: highlightView)
        let frameInSelf = highlightView.convert(highlightView.bounds, to: self)
        highlightLayer.path = UIBezierPath(roundedRect: frameInSelf, cornerRadius: highlightView.layer.cornerRadius).cgPath
        // Grey the selection when nothing there answers a tap, so "I can select
        // this but pressing it will do nothing" is legible at a glance rather
        // than only in the text. Theme work selects such elements constantly —
        // a label, a background — and they are perfectly valid selections.
        let inert = currentActionable == nil
        highlightLayer.strokeColor = (inert ? UIColor.systemGray : UIColor.systemPink).cgColor
        highlightLayer.fillColor = (inert ? UIColor.systemGray : UIColor.systemPink)
            .withAlphaComponent(0.12).cgColor

        // The second box, only when a tap would hit something else.
        if let actionable = currentActionable, actionable !== highlightView, actionable !== target {
            let f = actionable.convert(actionable.bounds, to: self)
            actionableLayer.path = UIBezierPath(roundedRect: f,
                                                cornerRadius: actionable.layer.cornerRadius).cgPath
        } else {
            actionableLayer.path = nil
        }

        // Inspect — pass the resolved identifier from spatial lookup
        // ALWAYS stated, because silence used to mean two opposite things:
        // "this is pressable and it's what you selected" and "nothing here is
        // pressable at all" both rendered as no line. Three states, three
        // answers.
        let actionableSummary: String? = {
            if let a = currentActionable {
                if a === target { return "this element" }
                let id = ScreenElementFinder.identifier(of: a).map { " [\($0)]" } ?? ""
                return "\(type(of: a))\(id)"
            }
            // No promise, but the resolution still holds try-and-see candidates
            // (accessibility activation cannot be predicted, only performed).
            // Say so — "untested" and "nothing" are different answers.
            let tryable = currentResolution?.candidates.filter { !$0.promised }.count ?? 0
            if tryable > 0 { return "untested — \(tryable) accessibility candidate\(tryable == 1 ? "" : "s") a tap will try" }
            return "none — nothing here responds to a tap"
        }()
        let stampIds = stampMatches.map(\.identifier)
        if isContinuousDrag,
           let prev = currentInfo,
           prev.view === target,
           lastHitLeaf === hitLeaf,
           prev.registryMatchView === match?.view,
           prev.registryStamps == stampIds,
           prev.actionableSummary == actionableSummary,
           prev.frame == target.frame,
           prev.frameInWindow == target.convert(target.bounds, to: nil) {
            currentTokenAnchor = prev.tokenAnchorView
            return
        }
        let info = InspectedView.inspect(target, depth: viewDepth(target), resolvedIdentifier: match?.identifier, hitLeaf: hitLeaf, registryStamps: stampIds, registryMatchView: match?.view, actionableSummary: actionableSummary)
        lastHitLeaf = hitLeaf
        currentTarget = target
        currentTokenAnchor = info.tokenAnchorView
        currentInfo = info
        session?.selectNative(info)
        onInspect?(info)
    }

    /// The element to inspect for a tapped `leaf`: the nearest enclosing ACTUATABLE
    /// view (so a tap on a button's gradient/title subview reports the button, and a
    /// tap on a text view's internal layout subview reports the text view), else the
    /// leaf itself. Already-actuatable leaves are returned unchanged.
    ///
    /// "Actuatable" is deliberately the same set the tap ladder can drive, not just
    /// `UIControl`: a `UITextView` is a `UIScrollView`, never a control, so promoting
    /// only to controls reported its private `_UITextLayoutView` — an anonymous
    /// class with no id — for every tap on a notes field.
    private func controlToInspect(for leaf: UIView) -> UIView {
        if isActuatable(leaf) { return leaf }
        var v = leaf.superview
        var hops = 0
        while let cur = v, hops < 8 {
            if isInspectorOwnView(cur) { break }
            if isActuatable(cur) { return cur }
            // Don't climb out through a scrolling container into unrelated UI —
            // the same boundary the actuation engine's gesture path respects.
            if cur is UIScrollView || cur is UIWindow { break }
            v = cur.superview
            hops += 1
        }
        return leaf
    }

    /// Whether a tap on this view means something the actuation ladder can perform:
    /// control actions, text focus, or a tap recognizer. Kept in step with
    /// `ScreenActuationEngine.performTap`'s rungs — a view the explorer promotes to
    /// but the engine can't press would just move the failure.
    private func isActuatable(_ v: UIView) -> Bool {
        if v is UIControl { return true }
        if v is UITextInput, v.canBecomeFirstResponder { return true }
        // A scrolling container's own tap recognizers are scroll and selection
        // machinery, not this element's semantics. Counting them made the
        // readout promise something the engine then refused: every miss inside
        // a List reported `actionable: UpdateCoalescingCollectionView` while
        // the trace said `gesture:stoppedAtBoundary`, and an inert label — the
        // one archetype whose correct answer is "nothing here responds to a
        // tap" — claimed to be pressable. `performTap` already draws this
        // boundary; drawing it in only one of the two places is what let them
        // disagree. Note a UITextView IS a UIScrollView and its caret-placing
        // recognizer IS real: the text-input rung above claims it first.
        if v is UIScrollView { return false }
        if v.gestureRecognizers?.contains(where: { $0.isEnabled && $0 is UITapGestureRecognizer }) == true { return true }
        return false
    }

    // `actionableTarget` / `actuatableView` are GONE, deliberately: they were
    // this file's second, parallel encoding of the actionability policy, and
    // the explorer's promise and the engine's behaviour drifted every time one
    // changed without the other. The promise now comes from
    // `ScreenActuationEngine.resolveTap` — the same computation the fire
    // actuates. `isActuatable` below survives only for target SELECTION
    // (promoting a decorative leaf to the control that owns it), which is a
    // picking concern, not an actionability one.

    /// The SwiftUI hosting view enclosing `view`, if any — the boundary of one
    /// SwiftUI island in a UIKit hierarchy. Everything below it is SwiftUI's own
    /// layout scaffolding (`_UIInheritedView`, platform view hosts, stamps), none
    /// of which names anything a developer wrote; the hosting view's generic
    /// parameter does. Matched by class name because the type is private to
    /// SwiftUI.
    private func hostingAncestor(of view: UIView) -> UIView? {
        var cur: UIView? = view
        var hops = 0
        while let v = cur, hops < 12 {
            if String(describing: type(of: v)).contains("HostingView") { return v }
            cur = v.superview
            hops += 1
        }
        return nil
    }

    /// True if `v` is part of the inspector's own overlay (the touch layer, the
    /// crosshair, the floating HUD panel's root view, or — for a
    /// launcher-presented overlay — the tagged host view). Checks `v` and its
    /// ancestor chain, so any descendant of the overlay is caught too. App views
    /// are never inside this subtree, so their ancestor walk returns false.
    private func isInspectorOwnView(_ v: UIView) -> Bool {
        var cur: UIView? = v
        while let c = cur {
            if c === self { return true }
            if c.tag == ripulViewExplorerOverlayTag { return true }
            cur = c.superview
        }
        return false
    }

    /// The launcher's tagged overlay host (walking up from the touch layer), or
    /// nil for the SwiftUI `.overlay` mount where the overlay shares the host's
    /// hosting view and there's no separate full-screen container to neutralise.
    private func inspectorOverlayRoot() -> UIView? {
        var cur: UIView? = self
        while let c = cur {
            if c.tag == ripulViewExplorerOverlayTag { return c }
            cur = c.superview
        }
        return nil
    }

    /// Deepest, frontmost view at `windowPoint` across the whole window tree,
    /// ignoring `isUserInteractionEnabled` and excluding the inspector's own
    /// overlay. Used when hitTest gives nothing usable.
    private func deepestView(in root: UIView, at windowPoint: CGPoint) -> UIView? {
        var best: UIView? = nil
        func walk(_ v: UIView) {
            for sub in v.subviews {
                guard !sub.isHidden, sub.alpha > 0.01, !isInspectorOwnView(sub) else { continue }
                let local = sub.convert(windowPoint, from: nil)
                let contains = sub.bounds.contains(local)
                // Zero-area containers clip nothing and must not gate the
                // descent — SwiftUI nests full-size content under them. See
                // `actuatableView`.
                guard contains || sub.bounds.width < 1 || sub.bounds.height < 1 else { continue }
                if contains { best = sub }
                walk(sub)
            }
        }
        walk(root)
        return best
    }

    /// Walk `view`'s subtree (ignoring `isUserInteractionEnabled`, which
    /// `hitTest` respects) and return the deepest, frontmost subview whose
    /// bounds contain `windowPoint`. Lets the inspector reach non-interactive
    /// leaves — labels, image views, decorative subviews — that hitTest skips.
    /// Excludes the inspector's own overlay so a hit on a container that also
    /// hosts the overlay (e.g. the top view controller's view) can't re-enter it.
    private func deepestDescendant(of view: UIView, at windowPoint: CGPoint) -> UIView {
        var best = view
        func walk(_ v: UIView) {
            for sub in v.subviews {
                guard !sub.isHidden, sub.alpha > 0.01, !isInspectorOwnView(sub) else { continue }
                let local = sub.convert(windowPoint, from: nil)
                let contains = sub.bounds.contains(local)
                // As above: a zero-area SwiftUI wrapper must be walked THROUGH,
                // not treated as a miss, or everything it contains is
                // unreachable to the refinement.
                guard contains || sub.bounds.width < 1 || sub.bounds.height < 1 else { continue }
                if contains { best = sub }
                walk(sub)
            }
        }
        walk(view)
        return best
    }

    private func viewDepth(_ view: UIView) -> Int {
        var d = 0
        var v: UIView? = view.superview
        while v != nil { d += 1; v = v?.superview }
        return d
    }
}

// MARK: - UIKit Representable

struct ViewInspectorTouchLayer: UIViewRepresentable {
    let session: InspectorSession
    let capturesTouches: Bool
    let selectsAppearance: Bool
    var hostWindow: UIWindow? = nil
    let onInspect: (InspectedView) -> Void
    let onCursorMoved: (CGPoint) -> Void
    let onElementTap: ((RipulElementTap) -> Void)?
    let onFireOutcome: ((String) -> Void)?

    func makeUIView(context: Context) -> ViewInspectorController {
        let v = ViewInspectorController(frame: .zero)
        v.session = session
        session.controller = v
        // The session is a `@StateObject` on the overlay and outlives this
        // controller, which is rebuilt on every mount. Seeding it from the fresh
        // controller keeps the two from disagreeing about pointer mode: a stale
        // `true` here would leave the lozenge armed AND make the controller's
        // `didSet` a no-op, so the first finger touch could never clear it.
        session.pointerActive = v.pointerActive
        v.capturesTouches = capturesTouches
        v.selectsAppearance = selectsAppearance
        v.hostWindow = hostWindow
        v.onInspect = onInspect
        v.onCursorMoved = onCursorMoved
        v.onElementTap = onElementTap
        v.onFireOutcome = onFireOutcome
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        return v
    }

    func updateUIView(_ uiView: ViewInspectorController, context: Context) {
        uiView.capturesTouches = capturesTouches
        uiView.selectsAppearance = selectsAppearance
        uiView.onInspect = onInspect
        uiView.onCursorMoved = onCursorMoved
        uiView.onElementTap = onElementTap
        uiView.onFireOutcome = onFireOutcome
    }
}

// MARK: - Crosshair Reticle

struct CrosshairReticle: View {
    let position: CGPoint
    let size: CGFloat = 28

    var body: some View {
        ZStack {
            // Circle
            Circle()
                .stroke(Color.pink, lineWidth: 2)
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.5), radius: 1, x: 0, y: 0)

            // Horizontal line
            Rectangle()
                .fill(Color.pink.opacity(0.75))
                .frame(width: size + 8, height: 2)

            // Vertical line
            Rectangle()
                .fill(Color.pink.opacity(0.75))
                .frame(width: 2, height: size + 8)

            // Center dot
            Circle()
                .fill(.white)
                .frame(width: 3, height: 3)
        }
        .position(position)
        .allowsHitTesting(false)
    }
}

// MARK: - Ruler Guides

/// Two thin, phone-wide alignment guides — one horizontal line spanning the full
/// screen width and one vertical line spanning the full height — crossing at
/// `position` (the inspector cursor). No measurements: they're purely for eyeballing
/// whether elements line up. The lines freeze wherever the cursor was last left, so
/// you can sweep a guide onto one element's edge, lift, and compare other elements
/// against the frozen line. Non-interactive and drawn edge-to-edge (`.ignoresSafeArea`
/// is applied by the caller).
struct RulerGuides: View {
    let position: CGPoint
    /// Distinct from the pink crosshair/highlight so the guides read as a separate tool.
    private let color = Color.cyan

    var body: some View {
        GeometryReader { geo in
            // Vertical line — full height, at the cursor's x
            Rectangle()
                .fill(color.opacity(0.9))
                .frame(width: 1, height: geo.size.height)
                .position(x: position.x, y: geo.size.height / 2)
                .shadow(color: .black.opacity(0.5), radius: 0.5)

            // Horizontal line — full width, at the cursor's y
            Rectangle()
                .fill(color.opacity(0.9))
                .frame(width: geo.size.width, height: 1)
                .position(x: geo.size.width / 2, y: position.y)
                .shadow(color: .black.opacity(0.5), radius: 0.5)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Appearance assignments

/// Shows what styles the selected element. Shared definitions are opened separately.
@available(iOS 16.0, *)
struct InspectorTokenSection: View {
    let view: UIView
    /// The view the person picked, when the explorer resolved it to the stamp `view`.
    var selected: UIView?
    @State private var refresh = 0

    var body: some View {
        let _ = refresh
        let readout = RipulTokenInspector.readout(for: view, selected: selected)
        let bindings = readout.bindings
        VStack(alignment: .leading, spacing: 10) {
            Text("Appearance")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.pink).textCase(.uppercase).tracking(0.5)
            if let note = readout.note {
                // Why nothing, or less than everything, could be named.
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .uiKitIdentifier("inspector.appearance.note")
            }
            ForEach(bindings) { binding in
                if binding.kind == .information || binding.isReadOnly {
                    RipulAppearanceRow(binding: binding)
                } else {
                    Button {
                        RipulThemeRemapSheetPresenter.present(binding: binding, view: view)
                    } label: {
                        HStack(spacing: 8) {
                            RipulAppearanceRow(binding: binding)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(binding.kind == .colourToken ? "View shared token details" : "View style assignment")
                    .uiKitIdentifier("inspector.appearance.\(binding.id)")
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pink.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
        .environment(\.colorScheme, .dark)
        .onReceive(NotificationCenter.default.publisher(for: .ripulThemeDidChange)) { _ in refresh += 1 }
    }
}

// MARK: - Appearance Tab

/// Theme assignments and persisted theme text for the selected element.
@available(iOS 16.0, *)
struct InspectorAppearanceTab: View {
    let info: InspectedView

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InspectorTokenSection(view: info.tokenAnchorView, selected: info.view)

            let textProperties = RipulElementText.properties(for: info.tokenAnchorView, identifier: info.accessibilityId)
            ForEach(textProperties) { assignment in
                TextPropertyRow(target: .element(assignment))
            }
            if textProperties.isEmpty {
                if let identifier = NativeTabTitleTheme.identifier(for: info.view, resolvedIdentifier: info.accessibilityId) {
                    NativeTextFields(target: .tabTitle(identifier), savesExplicitly: true)
                } else if let selector = info.nativeLabelCapture?.selector {
                    NativeTextFields(target: .label(selector), savesExplicitly: true)
                }
            }
        }
    }
}

// MARK: - Properties Tab

@available(iOS 16.0, *)
struct InspectorPropertiesTab: View {
    let info: InspectedView

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            section("Details") {
                copyableRow("Class", info.className, valueColor: .green)
                if let label = info.accessibilityLabel, !label.isEmpty {
                    row("a11y Label", label)
                }
                if info.tag != 0 {
                    row("Tag", "\(info.tag)")
                }
            }

            section("Find in source") {
                if let p = info.propertyRef {
                    copyableRow("Property", p, valueColor: .orange)
                }
                if let c = info.container {
                    copyableRow("Container", c, valueColor: .mint)
                }
                if let vc = info.owningViewController {
                    copyableRow("Controller", vc, valueColor: .cyan)
                }
                if let t = info.text {
                    copyableRow("Text", "\"\(t)\"", valueColor: .yellow)
                }
                if let img = info.imageName {
                    copyableRow("Image", img, valueColor: .yellow)
                }
                ForEach(info.controlActions, id: \.self) { action in
                    copyableRow("Action", action, valueColor: .orange)
                }
                if let rid = info.restorationIdentifier {
                    copyableRow("Restoration", rid)
                }
            }

            section("Geometry") {
                row("Frame", String(format: "%.0f, %.0f  %.0f x %.0f",
                    info.frame.origin.x, info.frame.origin.y,
                    info.frame.width, info.frame.height))
                row("Window", String(format: "%.0f, %.0f  %.0f x %.0f",
                    info.frameInWindow.origin.x, info.frameInWindow.origin.y,
                    info.frameInWindow.width, info.frameInWindow.height))
            }

            section("Appearance") {
                row("Alpha", String(format: "%.2f", info.alpha))
                row("Hidden", info.isHidden ? "YES" : "NO")
                row("Clips", info.clipsToBounds ? "YES" : "NO")
                if let bg = info.backgroundColor {
                    HStack(spacing: 8) {
                        Text("Background")
                            .foregroundStyle(.gray)
                            .frame(width: 90, alignment: .leading)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(bg))
                            .frame(width: 16, height: 16)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .stroke(.white.opacity(0.3), lineWidth: 0.5)
                            )
                        Text(bg.hexString)
                            .foregroundStyle(.white)
                    }
                    .font(.system(size: 11, design: .monospaced))
                }
            }

            section("Layer") {
                row("Corner R", String(format: "%.1f", info.layer.cornerRadius))
                if info.layer.borderWidth > 0 {
                    row("Border", String(format: "%.1f", info.layer.borderWidth))
                }
                if info.layer.shadowOpacity > 0 {
                    row("Shadow R", String(format: "%.1f", info.layer.shadowRadius))
                    row("Shadow α", String(format: "%.2f", info.layer.shadowOpacity))
                }
            }

            section("Hierarchy") {
                row("Children", "\(info.childCount)")
                row("Depth", "\(info.depth)")
            }

            // Diagnostic: show ancestor chain with identifiers
            section("Ancestors") {
                let ancestors = Self.ancestorChain(info.view, maxDepth: 12)
                ForEach(Array(ancestors.enumerated()), id: \.offset) { idx, entry in
                    HStack(spacing: 4) {
                        Text("↑\(idx)")
                            .foregroundStyle(.gray)
                            .frame(width: 24, alignment: .trailing)
                        Text(entry.className)
                            .foregroundStyle(.cyan)
                            .lineLimit(1)
                        if let aid = entry.identifier {
                            Text("[\(aid)]")
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }
                    }
                    .font(.system(size: 10, design: .monospaced))
                }
            }
        }
    }

    private struct AncestorEntry {
        let className: String
        let identifier: String?
    }

    private static func ancestorChain(_ view: UIView, maxDepth: Int) -> [AncestorEntry] {
        var result: [AncestorEntry] = []
        let registry = UIKitIdentifierRegistry.shared
        var current: UIView? = view.superview
        while let v = current, result.count < maxDepth {
            let name = String(describing: type(of: v))
            let regId = registry.identifier(for: v)
            let aid = v.accessibilityIdentifier
            let displayId = regId ?? ((aid != nil && !aid!.isEmpty) ? aid : nil)
            result.append(AncestorEntry(className: name, identifier: displayId))
            current = v.superview
        }
        return result
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.pink)
                .textCase(.uppercase)
                .tracking(0.5)
            content()
        }
        .padding(.bottom, 4)
    }

    private func row(_ key: String, _ value: String, valueColor: Color = .white) -> some View {
        HStack(spacing: 8) {
            Text(key)
                .foregroundStyle(.gray)
                .frame(width: 90, alignment: .leading)
            Text(value)
                .foregroundStyle(valueColor)
        }
        .font(.system(size: 11, design: .monospaced))
    }

    private func copyableRow(_ key: String, _ value: String, valueColor: Color = .white) -> some View {
        Button {
            UIPasteboard.general.string = value
        } label: {
            HStack(spacing: 8) {
                Text(key)
                    .foregroundStyle(.gray)
                    .frame(width: 90, alignment: .leading)
                Text(value)
                    .foregroundStyle(valueColor)
            }
            .font(.system(size: 11, design: .monospaced))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tree Tab

@available(iOS 16.0, *)
struct InspectorTreeTab: View {
    let selectedView: UIView
    let onSelect: (UIView) -> Void

    var body: some View {
        // Build tree from the window root so we always show the full hierarchy.
        // Auto-expand the path to the selected view.
        let root = windowRoot(for: selectedView)
        let ancestorSet = ancestors(of: selectedView)
        let tree = ViewTreeNode.build(from: root, maxDepth: 10)
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                TreeNodeRow(node: tree, selectedView: selectedView, expandedAncestors: ancestorSet, onSelect: onSelect)
            }
        }
    }

    private func windowRoot(for view: UIView) -> UIView {
        var v = view
        while let parent = v.superview { v = parent }
        return v
    }

    private func ancestors(of view: UIView) -> Set<ObjectIdentifier> {
        var set = Set<ObjectIdentifier>()
        var v: UIView? = view
        while let current = v {
            set.insert(ObjectIdentifier(current))
            v = current.superview
        }
        return set
    }
}

@available(iOS 16.0, *)
struct TreeNodeRow: View {
    let node: ViewTreeNode
    let selectedView: UIView
    let expandedAncestors: Set<ObjectIdentifier>
    let onSelect: (UIView) -> Void
    @State private var isExpanded: Bool

    init(node: ViewTreeNode, selectedView: UIView, expandedAncestors: Set<ObjectIdentifier>, onSelect: @escaping (UIView) -> Void) {
        self.node = node
        self.selectedView = selectedView
        self.expandedAncestors = expandedAncestors
        self.onSelect = onSelect
        // Auto-expand if this node is an ancestor of the selected view
        _isExpanded = State(initialValue: expandedAncestors.contains(ObjectIdentifier(node.view)))
    }

    private var isSelected: Bool {
        node.view === selectedView
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if !node.children.isEmpty {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9))
                        .foregroundStyle(.pink)
                        .frame(width: 14)
                        .onTapGesture { isExpanded.toggle() }
                } else {
                    Text("·")
                        .font(.system(size: 9))
                        .foregroundStyle(.gray.opacity(0.3))
                        .frame(width: 14)
                }

                Text(node.label)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(isSelected ? .pink : .cyan)
                    .fontWeight(isSelected ? .bold : .regular)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .onTapGesture { onSelect(node.view) }
            }
            .padding(.leading, CGFloat(node.depth) * 10)
            .frame(minHeight: 28)
            .padding(.vertical, 2)
            .background(isSelected ? Color.pink.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 3))

            if isExpanded {
                ForEach(node.children) { child in
                    TreeNodeRow(node: child, selectedView: selectedView, expandedAncestors: expandedAncestors, onSelect: onSelect)
                }
            }
        }
    }
}

// MARK: - Screen audit (completeness of runtime identity)

/// Walks a screen's live view tree and classifies every interactive/text control by whether it can
/// be identified at runtime — so "is this whole screen instrumented?" is a report you run, not a
/// claim. Runs after layout, so it sees EVERYTHING rendered (storyboard-only labels, programmatic
/// controls, outlet-less action buttons) that code-side enumeration structurally misses.
struct ScreenAudit {
    enum Bucket: Int { case anonymous = 0, auto = 1, named = 2 }

    struct Item: Identifiable {
        let id = UUID()
        let className: String
        let identity: String      // the resolved identity ("a11yId: …", "property: …", "text: …", "—")
        let bucket: Bucket
        weak var view: UIView?
    }

    let items: [Item]
    var named: Int { items.filter { $0.bucket == .named }.count }
    var auto: Int { items.filter { $0.bucket == .auto }.count }
    var anonymous: Int { items.filter { $0.bucket == .anonymous }.count }

    /// Shared by the Audit tab and screen_audit. Never select the SDK chrome window.
    @MainActor static func screenRoot(anchorView: UIView? = nil) -> UIView? {
        let anchorWindow = anchorView?.window
        let window = anchorWindow.flatMap { RipulChrome.isRipulWindow($0) ? nil : $0 }
            ?? RipulChrome.appWindow()
        guard var vc = window?.rootViewController else { return window }
        while let presented = vc.presentedViewController, !presented.isBeingDismissed { vc = presented }
        return vc.view
    }

    @MainActor static func run(on root: UIView) -> ScreenAudit {
        var items: [Item] = []

        func hasControlAncestor(_ v: UIView) -> Bool {
            var s = v.superview
            while let cur = s { if cur is UIControl { return true }; s = cur.superview }
            return false
        }
        // A standalone, auditable element: a control, or a text/tappable view that ISN'T inside a
        // control (so a button's internal label/image counts as the button, not twice).
        func isAuditable(_ v: UIView) -> Bool {
            if v is UIControl { return true }
            if hasControlAncestor(v) { return false }
            if v is UILabel || v is UITextField || v is UITextView { return true }
            if (v.gestureRecognizers ?? []).contains(where: { $0 is UITapGestureRecognizer }) { return true }
            return false
        }
        func empty(_ s: String?) -> Bool { (s ?? "").trimmingCharacters(in: .whitespaces).isEmpty }

        func classify(_ v: UIView) -> Item {
            let cls = String(describing: type(of: v))
            if let aid = v.accessibilityIdentifier, !empty(aid) {
                return Item(className: cls, identity: "a11yId: \(aid)", bucket: .named, view: v)
            }
            if let p = InspectedView.propertyReference(of: v) {
                return Item(className: cls, identity: "property: \(p)", bucket: .auto, view: v)
            }
            if let a = InspectedView.controlActions(of: v).first {
                return Item(className: cls, identity: "action: \(a)", bucket: .auto, view: v)
            }
            if let t = InspectedView.textContent(of: v), !empty(t) {
                return Item(className: cls, identity: "text: \"\(t)\"", bucket: .auto, view: v)
            }
            if let img = InspectedView.imageName(of: v) {
                return Item(className: cls, identity: "image: \(img)", bucket: .auto, view: v)
            }
            return Item(className: cls, identity: "—", bucket: .anonymous, view: v)
        }

        // A UIHostingController's root view → the hosted SwiftUI type name, else nil. Lets the audit
        // count a whole SwiftUI field (WacFieldGlassButton, …) as ONE unit instead of skipping it:
        // SwiftUI renders as internal _UIInheritedViews that match no UIKit control class.
        func hostingRootType(of v: UIView) -> String? {
            // NavigationStack/List can move rows into independent UIKit cells,
            // outside the original UIHostingController's root. They still expose
            // SwiftUI accessibility elements and stamps, not UIKit text controls.
            if String(describing: type(of: v)).hasPrefix("CellHostingView<") {
                return "SwiftUI row"
            }
            guard let vc = v.next as? UIViewController, vc.viewIfLoaded === v else { return nil }
            // Hosts often subclass UIHostingController to manage UIKit navigation.
            // The concrete subclass name contains no UIHostingController; inspect
            // its superclass chain or the audit silently misses its SwiftUI rows.
            var candidate: AnyClass? = type(of: vc)
            while let type = candidate {
                let cls = String(describing: type)
                if cls.contains("UIHostingController") || cls.contains("NavigationStackHostingController") {
                    if let lt = cls.firstIndex(of: "<"), let gt = cls.lastIndex(of: ">"), lt < gt {
                        return String(cls[cls.index(after: lt)..<gt])
                    }
                    return "SwiftUI"
                }
                candidate = class_getSuperclass(type)
            }
            return nil
        }
        // Any identifier stamped inside a host subtree → the hosted field is explicitly NAMED. Covers
        // both `.uiKitIdentifier` (a stamper view's accessibilityIdentifier) and standard SwiftUI
        // `.accessibilityIdentifier` (stored on the row's accessibility element, via accessibilityIdInTree).
        func stampedIdentifier(in v: UIView) -> String? {
            if let id = v.accessibilityIdentifier, !empty(id) { return id }
            return InspectedView.accessibilityIdInTree(v)
        }

        func walk(_ v: UIView) {
            let visible = !v.isHidden && v.alpha > 0.01
            if visible {
                if v.tag == ripulViewExplorerOverlayTag { return }   // skip our own overlay subtree
                // SwiftUI hosting boundary: don't descend into SwiftUI internals.
                if let hostType = hostingRootType(of: v) {
                    let cls = "UIHostingController<\(hostType)>"
                    // A List/Form exposes one combined accessibility element PER ROW — audit each so a
                    // partially-instrumented List shows its gaps, rather than collapsing to one unit
                    // (which would read green off the first row's id and hide the rest).
                    let rowIds = InspectedView.accessibilityElementIdentifiers(in: v)
                    if rowIds.count > 1 {
                        for (i, id) in rowIds.enumerated() {
                            if let id = id {
                                items.append(Item(className: "\(hostType) ▸ element", identity: "a11yId: \(id)", bucket: .named, view: v))
                            } else {
                                items.append(Item(className: "\(hostType) ▸ element[\(i)]", identity: "—", bucket: .anonymous, view: v))
                            }
                        }
                    } else if let id = rowIds.compactMap({ $0 }).first ?? stampedIdentifier(in: v) {
                        items.append(Item(className: cls, identity: "a11yId: \(id)", bucket: .named, view: v))
                    } else {
                        items.append(Item(className: cls, identity: "SwiftUI: \(hostType)", bucket: .auto, view: v))
                    }
                    return
                }
                if isAuditable(v) { items.append(classify(v)) }
                for sub in v.subviews { walk(sub) }
            }
        }
        walk(root)
        // Anonymous first (the only bucket that needs hand-tagging), then auto, then named.
        return ScreenAudit(items: items.sorted { $0.bucket.rawValue < $1.bucket.rawValue })
    }

    /// A copy-paste summary for the whole screen.
    func report() -> String {
        var lines = ["Screen audit — \(items.count) controls  ·  named \(named)  ·  auto \(auto)  ·  anonymous \(anonymous)", ""]
        for it in items { lines.append("\(bucketMark(it.bucket)) \(it.className) — \(it.identity)") }
        return lines.joined(separator: "\n")
    }
    private func bucketMark(_ b: Bucket) -> String { b == .named ? "✓" : (b == .auto ? "·" : "✗") }
}

// MARK: - Audit tab

/// The screen-completeness report inside the explorer: counts by bucket + the full control list,
/// anonymous first. Tap a row to jump-inspect it; copy the whole report.
@available(iOS 16.0, *)
struct InspectorAuditTab: View {
    let anchorView: UIView?
    let onSelect: (UIView) -> Void
    @State private var audit: ScreenAudit?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let audit = audit {
                HStack(spacing: 10) {
                    countPill("named", audit.named, .green)
                    countPill("auto", audit.auto, .cyan)
                    countPill("anon", audit.anonymous, audit.anonymous == 0 ? .gray : .red)
                    Spacer()
                    Button { rescan() } label: { badge("rescan", .white.opacity(0.15)) }.buttonStyle(.plain)
                    Button { UIPasteboard.general.string = audit.report(); copied = true } label: {
                        badge(copied ? "copied" : "copy", .pink.opacity(0.85))
                    }.buttonStyle(.plain)
                }
                Text(audit.anonymous == 0
                     ? "Every control is identifiable."
                     : "\(audit.anonymous) control(s) have no runtime identity — hand-tag these.")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(audit.anonymous == 0 ? .green : .red)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(audit.items) { item in row(item) }
                    }
                }
            } else {
                Text("Auditing…").font(.system(size: 11, design: .monospaced)).foregroundStyle(.gray)
            }
        }
        .onAppear { if audit == nil { rescan() } }
    }

    private func row(_ item: ScreenAudit.Item) -> some View {
        Button {
            if let v = item.view { onSelect(v) }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(color(item.bucket)).frame(width: 6, height: 6)
                Text(item.className).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
                Text(item.identity).font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.gray).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func color(_ b: ScreenAudit.Bucket) -> Color {
        b == .named ? .green : (b == .auto ? .cyan : .red)
    }
    private func countPill(_ label: String, _ n: Int, _ c: Color) -> some View {
        HStack(spacing: 4) {
            Text("\(n)").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(c)
            Text(label).font(.system(size: 9, design: .monospaced)).foregroundStyle(.gray)
        }
    }
    private func badge(_ t: String, _ bg: Color) -> some View {
        Text(t).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3).background(bg, in: RoundedRectangle(cornerRadius: 5))
    }

    private func rescan() {
        copied = false
        guard let root = screenRoot() else { audit = ScreenAudit(items: []); return }
        audit = ScreenAudit.run(on: root)
    }

    /// The screen to audit: the top-most view controller's view in the anchor's window (or the
    /// app's window) — the whole visible screen, independent of what's currently selected.
    /// Never the explorer's own chrome window, which is what `isKeyWindow` could hand back.
    private func screenRoot() -> UIView? {
        ScreenAudit.screenRoot(anchorView: anchorView)
    }
}

// MARK: - Settings tab

@available(iOS 16.0, *)
struct InspectorSettingsTab: View {
    /// Whether the crosshair reticule is hidden when the HUD is folded.
    /// Off by default so the reticule remains visible while folded.
    @AppStorage("viewInspector.hideReticuleWhenFolded") private var hideReticuleWhenFolded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Inspector settings")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.pink).textCase(.uppercase).tracking(0.5)

            Toggle(isOn: $hideReticuleWhenFolded) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hide reticule when folded")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white)
                    Text("Hide the crosshair when the panel is folded so it doesn't overlay the app.")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.gray)
                }
            }
            .tint(.pink)

            Spacer()
        }
    }
}

// MARK: - Macro tab (docs/plans/automation-macros/phase-2-recording-ui.md)

/// The Macro tab: start recording, watch the step list build live (each step
/// already live-executed by the time it appears — see `MacroRecorder`), delete
/// a bad step, Stop & Save. Screen-wide like Audit — doesn't depend on a
/// current selection, since the steps come from double-taps while recording,
/// not from `inspected`.
@available(iOS 16.0, *)
struct InspectorMacroTab: View {
    @Binding var isRecording: Bool
    /// Auto-pause between recorded steps (0 = off), persisted per device by
    /// the overlay's AppStorage.
    @Binding var autoPauseSeconds: Double
    let steps: [MacroStep]
    let onDelete: (IndexSet) -> Void
    let onStopAndSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Macro")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.pink).textCase(.uppercase).tracking(0.5)

            // Auto-pause: every recorded action after the first is preceded
            // by a fixed Pause step (see MacroRecordingAssembly for the rules).
            HStack(spacing: 8) {
                Toggle(isOn: Binding(
                    get: { autoPauseSeconds > 0 },
                    set: { autoPauseSeconds = $0 ? max(autoPauseSeconds, 1.0) : 0 }
                )) {
                    Text("Pause between steps")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white)
                }
                .tint(.pink)
                if autoPauseSeconds > 0 {
                    TextField("1.0", value: $autoPauseSeconds, format: .number)
                        .keyboardType(.decimalPad)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white)
                        .frame(width: 44)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    Text("s")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.gray)
                }
            }
            .uiKitIdentifier("InspectorMacroTab.autoPause")

            if isRecording {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 6, height: 6)
                    Text("Recording — tap once to fire it; double-tap to record a step")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white)
                }

                if steps.isEmpty {
                    Text("No steps yet.")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.gray)
                        .italic()
                } else {
                    stepList
                }

                Button {
                    onStopAndSave()
                } label: {
                    Text(steps.isEmpty ? "Stop (nothing to save)" : "Stop & Save (\(steps.count) step\(steps.count == 1 ? "" : "s"))")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(steps.isEmpty ? Color.gray.opacity(0.3) : Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
                .disabled(steps.isEmpty)
                .uiKitIdentifier("InspectorMacroTab.stopAndSaveButton")
            } else {
                Text("Record a sequence of taps/types/scrolls as a named macro the "
                    + "agent can later call as a single tool. Each step is live-executed "
                    + "as you record it — what works now is what replays later.")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.gray)

                Button {
                    isRecording = true
                } label: {
                    Text("● Start Recording")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(Color.pink.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                .uiKitIdentifier("InspectorMacroTab.startRecordingButton")
            }

            Spacer()
        }
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                HStack(spacing: 6) {
                    Text("\(index + 1).")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.gray)
                        .frame(width: 18, alignment: .trailing)
                    Text(step.recordedLabel)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        onDelete(IndexSet(integer: index))
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.gray)
                    }
                    .buttonStyle(.plain)
                    .uiKitIdentifier("InspectorMacroTab.deleteStep.\(index)")
                }
                .padding(.vertical, 2)
            }
        }
        .padding(6)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// The Stop & Save sheet: name, description, and parameters auto-detected from
/// `{{name}}` tokens already typed into any `.type` step while recording — no
/// separate "add a parameter" UI needed for the common case.
@available(iOS 16.0, *)
struct MacroSaveSheet: View {
    let steps: [MacroStep]
    let onSave: (RipulMacro) -> Void
    let onDiscard: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var parameterDescriptions: [String: String] = [:]

    private var detectedParameterNames: [String] {
        MacroParameterSubstitution.detectParameters(in: steps)
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !description.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Name") {
                    TextField("clock_in", text: $name)
                        .autocorrectionDisabled()
                        .uiKitIdentifier("MacroSaveSheet.nameField")
                }
                Section(themed: "Description (what the agent reads to decide when to use this)") {
                    TextField("Clocks in for the current shift.", text: $description, axis: .vertical)
                        .uiKitIdentifier("MacroSaveSheet.descriptionField")
                }
                if !detectedParameterNames.isEmpty {
                    Section(themed: "Parameters") {
                        ForEach(detectedParameterNames, id: \.self) { paramName in
                            TextField("What is {{\(paramName)}}?",
                                     text: Binding(get: { parameterDescriptions[paramName] ?? "" },
                                                   set: { parameterDescriptions[paramName] = $0 }))
                        }
                    }
                }
                Section(themed: "Steps (\(steps.count))") {
                    ForEach(steps) { step in
                        Text(step.recordedLabel)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }
            }
            .navigationTitle("Save Macro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Discard") { onDiscard(); dismiss() }
                        .uiKitIdentifier("MacroSaveSheet.discardButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!isValid)
                        .uiKitIdentifier("MacroSaveSheet.saveButton")
                }
            }
        }
    }

    private func save() {
        let parameters = detectedParameterNames.map {
            MacroParameter(name: $0, description: parameterDescriptions[$0] ?? "")
        }
        let now = Date()
        let macro = RipulMacro(id: "macro_\(UUID().uuidString)", name: MacroSlug.slug(from: name), description: description,
                               steps: steps, parameters: parameters, published: false,
                               createdAt: now, updatedAt: now)
        onSave(macro)
        dismiss()
    }
}

// MARK: - HUD Panel

@available(iOS 16.0, *)
private struct InspectorIdentityLozenge: View {
    @ObservedObject var session: InspectorSession
    @State private var copied = false
    @State private var copySequence = 0
    @State private var copiedAll = false
    @State private var copyAllSequence = 0
    private var kind: String { session.kind }
    /// Pointer mode only: hover is live and the next click will take the shot.
    private var armed: Bool { !session.pinned }
    /// Rows past this many scroll, so a long basket cannot push the panel off screen.
    private let visibleRows = 6
    private let rowHeight: CGFloat = 18

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                if session.pointerActive { reticle }
                identity
            }
            .padding(.horizontal, 8).frame(height: 22)
            .background(Color.orange.opacity(0.13), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.orange.opacity(armed && session.pointerActive ? 0.8 : 0.45), lineWidth: 1))
            if !session.collected.isEmpty { basket }
        }
    }

    /// Shift-clicked elements, one line each, copied together with one click.
    /// The lozenge above stays the live selection; this is the basket.
    private var basket: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text("\(session.collected.count) element\(session.collected.count == 1 ? "" : "s")")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.orange)
                Text(session.pointerActive ? "⇧ click adds" : "double-tap reticule adds")
                    .font(.system(size: 9)).foregroundStyle(.gray).lineLimit(1)
                Spacer(minLength: 0)
                Button { session.clearCollected() } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.gray)
                        .frame(width: 18, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear collected elements")
                .uiKitIdentifier("Inspector.collection.clear")
                Button {
                    session.copyCollected()
                    copiedAll = true
                    copyAllSequence += 1
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: copiedAll ? "checkmark" : "doc.on.doc")
                        Text(copiedAll ? "Copied" : "Copy all")
                    }
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(copiedAll ? .green : .orange)
                    .frame(height: 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copiedAll ? "Collected identities copied" : "Copy all collected identities")
                .accessibilityHint("Copies one identity per line to the clipboard")
                .uiKitIdentifier("Inspector.collection.copy")
            }
            .frame(height: 20)
            if session.collected.count > visibleRows {
                ScrollView(.vertical) { rows }
                    .frame(height: CGFloat(visibleRows) * rowHeight)
            } else {
                rows
            }
        }
        .padding(.horizontal, 8).padding(.bottom, 3)
        .background(Color.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.orange.opacity(0.45), lineWidth: 1))
        .uiKitIdentifier("Inspector.collection")
        .onChange(of: session.collected) { _ in copiedAll = false }
        .task(id: copyAllSequence) {
            guard copiedAll else { return }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { copiedAll = false }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(session.collected) { element in row(element) }
        }
    }

    private func row(_ element: InspectorCollectedElement) -> some View {
        HStack(spacing: 5) {
            Text(element.kind)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 32, alignment: .leading)
            Rectangle().fill(Color.orange.opacity(0.4)).frame(width: 1, height: 10)
            Text(element.identity)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(element == session.current ? Color.white : Color.white.opacity(0.72))
            Button { session.removeCollected(element) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.gray)
                    .frame(width: 18, height: rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(element.identity)")
            .uiKitIdentifier("Inspector.collection.remove")
        }
        .frame(height: rowHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(element.kind) \(element.identity)")
        .uiKitIdentifier("Inspector.collection.row")
    }

    /// The target. With a mouse attached the lozenge is where selection state
    /// lives: lit means hover is picking and the next click locks; dim means the
    /// shot is taken and pressing this takes another.
    ///
    /// Colour carries that on its own — do NOT add a pulse with `withAnimation`
    /// and `.repeatForever`. That sets the animation on the TRANSACTION, not on
    /// this icon, so every view updating in the same pass inherits it; driven off
    /// `armed` (which flips while the HUD re-renders) it left the whole floating
    /// panel bouncing and fading forever.
    private var reticle: some View {
        Button {
            if armed { session.pinned = true } else { session.armPointerSelection() }
        } label: {
            Image(systemName: "scope")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(armed ? Color.orange : Color.gray)
                .frame(width: 20, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(armed ? "Armed — click an element to select it" : "Select another element")
        .accessibilityHint(armed ? "Locks the element under the pointer" : "Arms the pointer for one more selection")
        .uiKitIdentifier("Inspector.reticle")
    }

    private var identity: some View {
        Button {
            session.copyIdentity()
            copied = true
            copySequence += 1
        } label: {
            HStack(spacing: 5) {
                if session.hasSelection {
                    Text(kind).foregroundStyle(.orange)
                        .font(.system(size: 9, weight: .semibold))
                    Rectangle().fill(Color.orange.opacity(0.4)).frame(width: 1, height: 10)
                }
                Text(session.identity ?? (session.pointerActive ? "Click an element" : "Select an element"))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(session.hasSelection ? .white : .gray)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(copied ? .green : .orange)
                    .font(.system(size: 9, weight: .semibold))
            }
            .frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!session.hasSelection)
        .accessibilityLabel(copied ? "Identity copied" : "Copy \(kind) identity")
        .accessibilityValue(session.identity ?? "No selection")
        .accessibilityHint("Copies the full identity to the clipboard")
        .uiKitIdentifier("Inspector.identity")
        .onChange(of: kind + (session.identity ?? "")) { _ in copied = false }
        .task(id: copySequence) {
            guard copied else { return }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { copied = false }
        }
    }

}

@available(iOS 16.0, *)
struct InspectorHUD: View {
    @ObservedObject var session: InspectorSession
    @State private var contextPreview: ComposerContextAttachmentDraft?
    @State private var captureContextTask: Task<Void, Never>?
    @State private var capturingContext = false
    /// Opened from the composer's `@` → Element: shows the Add to chat bar.
    @ObservedObject private var chatPick = ExplorerChatPick.shared
    /// Folded-header Copy all feedback. The basket itself lives in the
    /// selection toolbar, which a folded HUD does not show — and folded is how
    /// the HUD is used on Catalyst — so the header carries the count and the
    /// one-click copy too.
    @State private var foldedCopied = false
    @State private var foldedCopySequence = 0
    let inspected: InspectedView?
    let history: [UIView]
    @Binding var folded: Bool
    @Binding var showRulers: Bool
    let consoleAction: (() -> Void)?
    let onUp: () -> Void
    /// Next element behind the selection under the reticule (z-order, not tree).
    let onDown: () -> Void
    let onBack: () -> Void
    let onExit: () -> Void
    let onSelectView: (UIView) -> Void
    /// Panel size, owned by `RipulFloatingPanel` (which also owns the resize grip
    /// and its gesture). Width is applied directly; height bounds the scroll area,
    /// so a folded HUD hugs its header instead of stretching to the stored height.
    let size: CGSize
    /// Macro recording (docs/plans/automation-macros/phase-2-recording-ui.md) —
    /// additive to the existing params above.
    @Binding var isRecording: Bool
    /// Auto-pause between recorded steps (0 = off), persisted by the overlay.
    @Binding var autoPauseSeconds: Double
    let recordedSteps: [MacroStep]
    let onDeleteStep: (IndexSet) -> Void
    let onStopAndSave: () -> Void
    /// Shared with the touch layer so tab selection also selects the input mode.
    @Binding var tab: InspectorTab
    /// Design (theme-first, the default) or Advanced (every developer tool).
    @Binding var mode: InspectorMode
    /// Host shortcut buttons for Design mode. Nil reads
    /// `RipulViewExplorer.designShortcuts` live.
    let shortcuts: [RipulExplorerShortcut]?
    /// Bumped after a shortcut tap or a host reload so `isOn` is re-read.
    @State private var shortcutRefresh = 0

    private var isDesign: Bool { mode == .design }

    init(session: InspectorSession, inspected: InspectedView?, history: [UIView], folded: Binding<Bool>, showRulers: Binding<Bool>,
         consoleAction: (() -> Void)?, onUp: @escaping () -> Void, onDown: @escaping () -> Void, onBack: @escaping () -> Void,
         onExit: @escaping () -> Void, onSelectView: @escaping (UIView) -> Void, size: CGSize,
         isRecording: Binding<Bool>, autoPauseSeconds: Binding<Double>, recordedSteps: [MacroStep],
         onDeleteStep: @escaping (IndexSet) -> Void, onStopAndSave: @escaping () -> Void,
         tab: Binding<InspectorTab>, mode: Binding<InspectorMode>, shortcuts: [RipulExplorerShortcut]?) {
        self.session = session
        self.inspected = inspected
        self.history = history
        self._folded = folded
        self._showRulers = showRulers
        self.consoleAction = consoleAction
        self.onUp = onUp
        self.onDown = onDown
        self.onBack = onBack
        self.onExit = onExit
        self.onSelectView = onSelectView
        self.size = size
        self._isRecording = isRecording
        self._autoPauseSeconds = autoPauseSeconds
        self.recordedSteps = recordedSteps
        self.onDeleteStep = onDeleteStep
        self.onStopAndSave = onStopAndSave
        self._tab = tab
        self._mode = mode
        self.shortcuts = shortcuts
    }

    /// Declaration order is tab order.
    enum InspectorTab: String, CaseIterable {
        case properties = "Details"
        case layout = "Layout"
        case edit = "Appearance"
        case eval = "Eval"
        case tree = "Tree"
        case audit = "Audit"
        case macro = "Macro"
        case settings = "Settings"

        /// SF Symbol for tabs shown as an icon; nil renders the text label.
        var symbol: String? {
            switch self {
            case .properties: return "list.bullet.rectangle"
            case .settings: return "gearshape"
            case .macro: return "record.circle"
            case .edit, .tree, .audit, .layout, .eval: return nil
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            header

            // Outside the fold: folding to use the app keeps the way back.
            if chatPick.isActive { chatReturnBar }

            if !folded {
                selectionToolbar
                // Design mode has one job (Appearance), so no tab bar — the
                // host's shortcuts take that row instead.
                if isDesign {
                    shortcutBar
                } else {
                    tabBar
                }

                // Body
                ScrollView {
                    bodyContent
                        .padding(10)
                }
                .frame(maxHeight: max(60, size.height - 144))
            }
        }
        .frame(width: size.width)
        .background(Color.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 10))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(.white.opacity(0.15), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
        .fixedSize()
        // The HUD always has a dark surface, even when its host app is light.
        // Resolve all adaptive labels and controls against that surface.
        .environment(\.colorScheme, .dark)
        .ripulSheet(item: $contextPreview) { draft in
            ComposerContextPreview(item: draft.item) { attachment in
                draft.attach(attachment)
                folded = true
            }
        }
        .onDisappear { captureContextTask?.cancel() }
        .onChange(of: session.web != nil) { isWeb in
            if isWeb && (tab == .audit || tab == .macro) { tab = .properties }
            if !isWeb && tab == .eval { tab = .properties }
        }
    }

    private var selectionToolbar: some View {
        VStack(alignment: .leading, spacing: 6) {
            InspectorIdentityLozenge(session: session)
            if !isDesign { developerActions }
            if let error = session.error { Text(error).foregroundStyle(.orange).textSelection(.enabled) }
            if session.interacting { Text("Interact with the app. Tap the hand to resume inspecting.").foregroundStyle(.cyan) }
        }
        .font(.system(size: 10, design: .monospaced))
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    /// Host shortcuts, one tap each. Toggle shortcuts render active while on.
    @ViewBuilder private var shortcutBar: some View {
        let _ = shortcutRefresh
        let items = shortcuts ?? RipulViewExplorer.designShortcuts
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items) { shortcut in
                        Button {
                            shortcut.action(RipulExplorerShortcutContext(
                                element: session.web == nil && session.hasSelection ? session.controller?.currentElementTap : nil,
                                identity: session.identity,
                                isWeb: session.web != nil))
                            shortcutRefresh += 1
                            switch shortcut.afterAction {
                            case .stay: break
                            case .fold: withAnimation(.easeInOut(duration: 0.2)) { folded = true }
                            case .close: onExit()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: shortcut.systemImage)
                                Text(shortcut.title).lineLimit(1)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .modifier(HudButtonChrome(disabled: false, tone: .pink, active: shortcut.isOn?() ?? false))
                        }
                        .buttonStyle(.plain)
                        .uiKitIdentifier("Inspector.shortcut.\(shortcut.id)")
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
            .background(.white.opacity(0.04))
            .overlay(alignment: .bottom) {
                Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
            }
            .onReceive(NotificationCenter.default.publisher(for: .ripulExplorerShortcutsDidChange)) { _ in
                shortcutRefresh += 1
            }
        } else {
            Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
                .onReceive(NotificationCenter.default.publisher(for: .ripulExplorerShortcutsDidChange)) { _ in
                    shortcutRefresh += 1
                }
        }
    }

    private var developerActions: some View {
        HStack(spacing: 7) {
            if tab != .edit {
                hudIconButton(session.pinned ? "pin.fill" : "pin", label: "Pin selection", disabled: !session.hasSelection,
                    tone: .pink, active: session.pinned) { session.pinned.toggle() }
                    .uiKitIdentifier("Inspector.pin")
            }
            hudIconButton("doc.on.doc", label: "Copy reference", disabled: !session.hasSelection) { session.copy() }
                .uiKitIdentifier("Inspector.copy")
            if tab != .edit {
                hudButton("Activate", disabled: !session.hasSelection) { session.activate() }
                    .uiKitIdentifier("Inspector.activate")
            }
            // A pick for the chat has its own Add to chat bar; one way back.
            if !chatPick.isActive {
                hudButton(capturingContext ? "Capturing…" : "Attach element", disabled: !session.hasSelection || capturingContext) {
                    captureElement { contextPreview = $0 }
                }.uiKitIdentifier("Inspector.attachElement")
            }
            Spacer(minLength: 0)
            hudIconButton("hand.point.up.left", label: session.interacting ? "Resume inspecting" : "Interact with app",
                tone: .cyan, active: session.interacting) {
                session.interacting.toggle()
                if !session.interacting { session.refresh() }
            }.uiKitIdentifier("Inspector.interact")
        }
    }

    /// Both attach paths capture the same way: pinned, so the selection holds
    /// while the snapshot is taken, and errors land under the lozenge.
    private func captureElement(then use: @escaping @MainActor (ComposerContextAttachmentDraft) -> Void) {
        capturingContext = true
        session.error = nil
        session.pinned = true
        captureContextTask = Task { @MainActor in
            defer { capturingContext = false }
            do { use(try await RipulViewExplorer.prepareSelectedElementAttachment()) }
            catch is CancellationError { }
            catch { if !Task.isCancelled { session.error = error.localizedDescription } }
        }
    }

    /// The way back to the chat that opened this pick, under the header so it
    /// survives folding.
    private var chatReturnBar: some View {
        Button {
            captureElement { RipulViewExplorer.finishChatPick(with: $0) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: capturingContext ? "hourglass" : "arrow.uturn.backward")
                Text(capturingContext ? "Adding…" : session.hasSelection ? "Add to chat" : "Tap an element to add to the chat")
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .modifier(HudButtonChrome(disabled: !session.hasSelection || capturingContext, tone: .green,
                                      active: session.hasSelection && !capturingContext))
        }
        .buttonStyle(.plain)
        .disabled(!session.hasSelection || capturingContext)
        .accessibilityHint("Attaches the selected element to your message and returns to the chat")
        .uiKitIdentifier("Inspector.addToChat")
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    private var header: some View {
        HStack(spacing: 6) {
            // Title — tap to fold
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { folded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(folded ? "▸" : "▾")
                    // Compact, consistent identity for both native and web targets.
                    Image(systemName: isDesign ? "paintbrush.pointed" : "scope")
                        .font(.system(size: 12, weight: .bold))
                        .accessibilityLabel(isDesign ? "Design" : "Inspector")
                    Text(folded && session.hasSelection ? session.label : (isDesign ? "Design" : "Inspector"))
                        .layoutPriority(1).lineLimit(1).foregroundStyle(.white)
                    if folded, !session.collected.isEmpty {
                        HStack(spacing: 2) {
                            Image(systemName: "rectangle.stack")
                            Text("\(session.collected.count)")
                        }
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5).frame(height: 15)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .accessibilityLabel("\(session.collected.count) collected elements")
                        .uiKitIdentifier("Inspector.fold.collectedCount")
                    }
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color.pink.opacity(0.8))
            }
            .buttonStyle(.plain)
            .uiKitIdentifier("Inspector.fold")

            Spacer()

            if folded, !session.collected.isEmpty {
                hudIconButton(foldedCopied ? "checkmark" : "doc.on.doc",
                              label: foldedCopied ? "Collected identities copied" : "Copy all collected identities",
                              tone: foldedCopied ? .green : .orange) {
                    session.copyCollected()
                    foldedCopied = true
                    foldedCopySequence += 1
                }
                .uiKitIdentifier("Inspector.fold.copyCollected")
                .task(id: foldedCopySequence) {
                    guard foldedCopied else { return }
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if !Task.isCancelled { foldedCopied = false }
                }
                .onChange(of: session.collected) { _ in foldedCopied = false }
            }

            if isDesign {
                hudButton("Advanced") {
                    withAnimation(.easeInOut(duration: 0.2)) { mode = .developer; folded = false }
                }
                .accessibilityHint("Shows the developer tools")
                .uiKitIdentifier("InspectorHUD.advancedButton")
            } else {
                hudIconButton("paintbrush.pointed", label: "Design mode", tone: .pink) {
                    withAnimation(.easeInOut(duration: 0.2)) { mode = .design }
                }
                .uiKitIdentifier("InspectorHUD.designButton")
                if let consoleAction {
                    hudIconButton("terminal", label: "Console", tone: .cyan, action: consoleAction)
                        .uiKitIdentifier("InspectorHUD.consoleButton")
                }
                if tab != .edit {
                    hudIconButton("record.circle", label: isRecording ? "Stop Recording" : "Record Macro", disabled: session.web != nil,
                                  tone: .red, active: isRecording) {
                        if isRecording { onStopAndSave() } else { isRecording = true; tab = .macro; folded = false }
                    }
                    .uiKitIdentifier("InspectorHUD.recordButton")
                }
                hudIconButton("ruler", label: "Ruler", tone: .cyan, active: showRulers) { showRulers.toggle() }
                    .uiKitIdentifier("InspectorHUD.rulersButton")
                hudIconButton("arrow.uturn.backward", label: "Back", disabled: session.historyCount == 0, action: onBack)
                    .uiKitIdentifier("InspectorHUD.backButton")
            }
            hudIconButton("arrow.up", label: "Parent element", disabled: !session.canGoUp, action: onUp)
                .uiKitIdentifier("InspectorHUD.upButton")
            hudIconButton("arrow.down", label: "Element behind", disabled: !session.hasSelection, action: onDown)
                .uiKitIdentifier("InspectorHUD.downButton")
            hudIconButton("xmark", label: "Close Inspector", tone: .red, action: onExit)
                .uiKitIdentifier("InspectorHUD.exitButton")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.pink.opacity(0.2))
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 2) {
            ForEach(InspectorTab.allCases.filter { session.web == nil ? $0 != .eval : ($0 != .audit && $0 != .macro) }, id: \.self) { t in
                Button {
                    tab = t
                } label: {
                    Group {
                        if let symbol = t.symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 12, weight: tab == t ? .bold : .medium))
                                .accessibilityLabel(t.rawValue)
                        } else {
                            Text(t.rawValue)
                                .font(.system(size: 11, weight: tab == t ? .bold : .medium, design: .monospaced))
                        }
                    }
                    .foregroundStyle(tab == t ? Color.pink.opacity(0.8) : .gray)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) {
                        if tab == t {
                            Rectangle()
                                .fill(Color.pink)
                                .frame(height: 2)
                        }
                    }
                }
                .buttonStyle(.plain)
                .uiKitIdentifier("Inspector.tab.\(t.rawValue.lowercased())")
            }
            Spacer()
        }
        .padding(.horizontal, 6)
        }
        .background(.white.opacity(0.04))
        .overlay(alignment: .bottom) {
            Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
        }
    }

    @ViewBuilder private var bodyContent: some View {
        if tab == .audit {
            // Screen-wide — works with or without a current selection.
            InspectorAuditTab(anchorView: inspected?.view, onSelect: onSelectView)
        } else if tab == .settings {
            InspectorSettingsTab()
        } else if tab == .macro {
            // Screen-wide too — recording doesn't depend on a current selection.
            InspectorMacroTab(isRecording: $isRecording, autoPauseSeconds: $autoPauseSeconds,
                              steps: recordedSteps,
                              onDelete: onDeleteStep, onStopAndSave: onStopAndSave)
        } else if let web = session.web {
            InspectorWebPanel(session: session, tab: tab, element: web).id(web.id)
        } else if let info = inspected {
            switch tab {
            case .properties, .layout:
                InspectorPropertiesTab(info: info)
            case .edit:
                InspectorAppearanceTab(info: info)
                    .id(ObjectIdentifier(info.view))   // reset editor state per selection
            case .tree:
                InspectorTreeTab(selectedView: info.view, onSelect: onSelectView)
            case .audit, .settings, .macro, .eval:
                EmptyView()   // handled above
            }
        } else {
            Text(chatPick.isActive
                 ? "Tap the element you want to ask about, then Add to chat. Fold the panel to use the app first."
                 : isDesign
                 ? "Tap anything on screen to change how it looks. Fold the panel to use the app."
                 : tab == .edit
                 ? "Tap an element to edit its appearance. Drag anywhere to move the reticule precisely. Fold the panel to interact with the app."
                 : "Drag to inspect native or web elements. Tap to pin; use Activate to press. Fold the panel to interact with the app.")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.gray)
                .italic()
        }
    }

    private func hudButton(_ label: String, disabled: Bool = false, tone: Color = .white, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, design: .monospaced))
                .modifier(HudButtonChrome(disabled: disabled, tone: tone, active: active))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    /// Icon-only variant of `hudButton`, same chrome. `label` is the accessibility
    /// name — it's also what the View Explorer reports when inspecting itself.
    private func hudIconButton(_ systemName: String, label: String, disabled: Bool = false, tone: Color = .white, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 14)   // fixed so icon buttons stay optically even
                .accessibilityLabel(label)
                .modifier(HudButtonChrome(disabled: disabled, tone: tone, active: active))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

/// Which face the explorer shows. Design is theme-first — selection plus
/// Appearance and the host's shortcuts; Advanced (`developer`) adds the tabs,
/// macro recording and inspection tools. Persisted as "viewInspector.mode".
enum InspectorMode: String {
    case design
    case developer
}

/// Shared chrome for the HUD header buttons — the only difference between the text
/// and icon variants is what sits inside it.
@available(iOS 16.0, *)
private struct HudButtonChrome: ViewModifier {
    /// Fixed content box, so every toolbar button is the same height regardless of
    /// what it holds. Left to intrinsic sizing, an SF Symbol and a line of
    /// monospaced text report different heights and the row comes out ragged.
    static let contentHeight: CGFloat = 15

    let disabled: Bool
    let tone: Color
    let active: Bool

    func body(content: Content) -> some View {
        content
            .foregroundStyle(disabled ? .gray.opacity(0.4) : (active ? .black : tone))
            .frame(height: Self.contentHeight)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(
                active
                    ? tone.opacity(0.9)
                    : (tone == .red ? Color.red.opacity(0.25) : Color.white.opacity(0.12)),
                in: RoundedRectangle(cornerRadius: 4)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(
                        active
                            ? tone
                            : (tone == .red ? Color.red.opacity(0.4) : Color.white.opacity(0.2)),
                        lineWidth: 1
                    )
            )
    }
}

// MARK: - Main Overlay View

@available(iOS 16.0, *)
public struct ViewInspectorOverlay: View {
    @Binding var isActive: Bool
    let elementTapAction: ((RipulElementTap) -> Void)?
    let consoleAction: (() -> Void)?
    let macroRecordedAction: ((RipulMacro) -> Void)?
    /// Launched straight into record mode ( the library's "Record new" entry
    /// point) — the Macro tab is armed from the start.
    let startRecording: Bool
    /// The HOST window to hit-test when picking — set when the explorer runs
    /// in its own overlay window (`RipulViewExplorer.present`); nil when the
    /// overlay is embedded in the host's own view hierarchy (pick against
    /// the enclosing window instead).
    let hostWindow: UIWindow?
    @StateObject private var session = InspectorSession()
    private var inspected: InspectedView? { session.native }
    @State private var cursorPosition: CGPoint = .zero
    @State private var containerSize: CGSize = .zero
    private var history: [UIView] { [] }
    /// When folded, the HUD header stays visible but touch capture is removed so
    /// normal app interaction resumes. The crosshair reticule can optionally stay
    /// visible via the settings panel.
    @AppStorage("viewInspector.folded") private var folded = false
    /// Whether to hide the crosshair reticule when the HUD is folded.
    /// Off by default so the reticule remains visible when folded.
    @AppStorage("viewInspector.hideReticuleWhenFolded") private var hideReticuleWhenFolded = false
    /// Phone-wide alignment rulers — two thin lines crossing at the cursor,
    /// extending to the screen edges. Persists across sessions like `folded`.
    @AppStorage("viewInspector.rulers") private var showRulers = false
    /// Design until the user picks Advanced; remembered across launches.
    @AppStorage("viewInspector.mode") private var mode: InspectorMode = .design
    /// Design-mode shortcut buttons; nil uses `RipulViewExplorer.designShortcuts`.
    let designShortcuts: [RipulExplorerShortcut]?

    // MARK: Macro recording state (docs/plans/automation-macros/phase-2-recording-ui.md)
    //
    // Additive to the existing state above — recording never moves ownership
    // of `inspected`/`history`/`currentView`. Appearance is a separate selection
    // mode; double-tap recording is available only outside Appearance.
    @State private var selectedTab: InspectorHUD.InspectorTab
    @State private var isRecording = false
    @State private var recordedSteps: [MacroStep] = []
    /// The just-confirmed double-tap while recording — drives the action
    /// chooser. Cleared once an action is picked (or the dialog is dismissed).
    @State private var pendingRecordTap: RipulElementTap?
    @State private var showTypeTextAlert = false
    /// Value-entry prompt for a `.setValue` step — same deferred-alert shape as
    /// the type prompt: the chooser must dismiss before an alert can present.
    @State private var showSetValueAlert = false
    @State private var typeTextInput = ""
    /// The view a Type step targets — held separately from `pendingRecordTap`
    /// because the text-entry alert presents AFTER the chooser dialog
    /// dismisses (SwiftUI can't stack two presentations on one state change).
    @State private var typeTextTarget: UIView?
    @State private var recordingError: String?
    @State private var showSaveSheet = false
    /// Transient outcome of a single-tap fire ("via uicontrol", "not
    /// tappable") shown as a pill — auto-hides shortly after.
    @State private var fireOutcome: String?
    /// Auto-pause between recorded steps: 0 = off; otherwise each recorded
    /// action after the first is preceded by a fixed `Pause Ns` step.
    /// Persisted per device so the setting survives sessions.
    @AppStorage("viewInspector.macroAutoPauseSeconds") private var autoPauseSeconds: Double = 0

    public init(isActive: Binding<Bool>, elementTapAction: ((RipulElementTap) -> Void)? = nil,
               consoleAction: (() -> Void)? = nil, macroRecordedAction: ((RipulMacro) -> Void)? = nil,
               startRecording: Bool = false, hostWindow: UIWindow? = nil,
               designShortcuts: [RipulExplorerShortcut]? = nil) {
        self._isActive = isActive
        self.designShortcuts = designShortcuts
        self.elementTapAction = elementTapAction
        self.consoleAction = consoleAction
        self.macroRecordedAction = macroRecordedAction
        self.startRecording = startRecording
        self.hostWindow = hostWindow
        self._isRecording = State(initialValue: startRecording)
        self._selectedTab = State(initialValue: startRecording ? .macro : .edit)
    }

    public var body: some View {
        if isActive {
            ZStack {
                // Touch capture layer — mounted whenever the explorer is active.
                // Folding only collapses the HUD; the reticule stays movable/inspectable.
                ViewInspectorTouchLayer(
                    session: session, capturesTouches: !session.interacting && !folded,
                    selectsAppearance: selectedTab == .edit,
                    hostWindow: hostWindow,
                    onInspect: { _ in },
                    onCursorMoved: { pos in
                        cursorPosition = pos
                    },
                    onElementTap: { tap in
                        guard selectedTab != .edit else { return }
                        if isRecording {
                            pendingRecordTap = tap
                        } else {
                            elementTapAction?(tap)
                        }
                    },
                    onFireOutcome: { outcome in
                        fireOutcome = outcome
                        Task {
                            // A successful fire is a glance; a FAILURE carries
                            // the whole trace and is the thing worth reading and
                            // copying, so it stays up long enough to tap.
                            let visible: UInt64 = outcome.hasPrefix("via ") ? 1_500_000_000 : 8_000_000_000
                            try? await Task.sleep(nanoseconds: visible)
                            if fireOutcome == outcome { fireOutcome = nil }
                        }
                    }
                )
                .ignoresSafeArea()

                // Fire-outcome pill — a dead tap reports itself ("not
                // tappable") instead of silently doing nothing.
                if let fireOutcome {
                    // Tap to copy: the pill is the ONLY place a fire's trace
                    // appears, and a trace is too long to retype off a phone.
                    Text(fireOutcome + (fireOutcome.hasPrefix("via ") ? "" : "  ⧉ tap to copy"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 60)
                        .padding(.horizontal, 16)
                        .allowsHitTesting(!fireOutcome.hasPrefix("via "))
                        .onTapGesture {
                            UIPasteboard.general.string = fireOutcome
                            self.fireOutcome = "copied"
                        }
                        .transition(.opacity)
                        .uiKitIdentifier("ViewInspectorOverlay.fireOutcomePill")
                }

                // Crosshair — shown when unfolded; when folded it stays visible
                // unless the user enables "Hide reticule when folded" in Settings.
                if !session.interacting && (!folded || !hideReticuleWhenFolded) {
                    CrosshairReticle(position: cursorPosition)
                        .ignoresSafeArea()
                }

                // Phone-wide alignment rulers — shown in both folded and unfolded
                // states so you can freeze a guide on an element's edge, fold to
                // interact with the app, and still compare against the frozen line.
                if showRulers {
                    RulerGuides(position: cursorPosition)
                        .ignoresSafeArea()
                }

                // HUD — always visible. RipulFloatingPanel owns move, resize, safe-area
                // clamping and the position/size persistence (keys "viewInspector.posX",
                // ".posY", ".w", ".h"); the grip is hidden while folded.
                RipulFloatingPanel(
                    storageKey: "viewInspector",
                    defaultSize: CGSize(width: max(1, min(360, containerSize.width - 16)),
                                        height: max(1, containerSize.height * 0.3)),
                    minSize: CGSize(width: 220, height: 180),
                    showsResizeGrip: !folded,
                    avoidsKeyboard: false,
                    movesToWindowEdges: true
                ) { size in
                    InspectorHUD(
                        session: session,
                        inspected: inspected,
                        history: history,
                        folded: $folded,
                        showRulers: $showRulers,
                        consoleAction: consoleAction,
                        onUp: navigateUp,
                        onDown: { session.down() },
                        onBack: navigateBack,
                        onExit: { isActive = false },
                        onSelectView: selectView,
                        size: size,
                        isRecording: $isRecording,
                        autoPauseSeconds: $autoPauseSeconds,
                        recordedSteps: recordedSteps,
                        onDeleteStep: { offsets in recordedSteps.remove(atOffsets: offsets) },
                        onStopAndSave: { isRecording = false; showSaveSheet = true },
                        tab: $selectedTab,
                        mode: $mode,
                        shortcuts: designShortcuts
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .ignoresSafeArea()
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                let firstLayout = containerSize == .zero
                containerSize = size
                cursorPosition = firstLayout ? CGPoint(x: size.width / 2, y: size.height / 2)
                    : CGPoint(x: min(max(0, cursorPosition.x), size.width), y: min(max(0, cursorPosition.y), size.height))
            }
            .transition(.opacity)
            .onAppear {
                // Recording lives in Advanced, so a record launch opens there.
                if startRecording { mode = .developer }
                selectedTab = startRecording ? .macro : .edit
                folded = false
                if selectedTab == .edit { enterAppearanceMode() }
            }
            .onDisappear { session.close() }
            .onChange(of: selectedTab) { tab in
                if tab == .edit { enterAppearanceMode() }
            }
            .onChange(of: mode) { mode in
                // Design shows Appearance only. Entering it pauses recording
                // and keeps the draft, same as choosing the Appearance tab.
                if mode == .design, selectedTab != .edit { selectedTab = .edit }
            }
            .onChange(of: folded) { value in
                if value { session.clearWebHighlight() } else { session.refresh() }
            }
            .onChange(of: session.interacting) { value in
                if value { session.clearWebHighlight() }
            }
            .modifier(RecordingPresentationModifier(
                pendingRecordTap: $pendingRecordTap,
                showTypeTextAlert: $showTypeTextAlert,
                showSetValueAlert: $showSetValueAlert,
                onCommitSetValueStep: commitSetValueStep,
                typeTextInput: $typeTextInput,
                recordingError: $recordingError,
                showSaveSheet: $showSaveSheet,
                recordedSteps: recordedSteps,
                onChooseAction: chooseRecordingAction,
                onCommitTypeStep: commitTypeStep,
                onSaveMacro: { macro in macroRecordedAction?(macro); recordedSteps = [] },
                onDiscardRecording: { recordedSteps = [] }
            ))
        }
    }

    private func enterAppearanceMode() {
        // Keep the draft steps so recording can be resumed explicitly in Macro.
        isRecording = false
        pendingRecordTap = nil
        showTypeTextAlert = false
        showSetValueAlert = false
        showSaveSheet = false
        typeTextTarget = nil
        typeTextInput = ""
        recordingError = nil
        fireOutcome = nil
        session.pinned = false
        session.interacting = false
    }

    /// The macro-recording presentation stack (action chooser dialog, type
    /// alert, error alert, save sheet), lifted out of `body` — the overlay's
    /// body expression grew past the type checker's budget once recording
    /// joined it, and this split is what keeps `body` checkable.
    private struct RecordingPresentationModifier: ViewModifier {
        @Binding var pendingRecordTap: RipulElementTap?
        @Binding var showTypeTextAlert: Bool
        @Binding var showSetValueAlert: Bool
        let onCommitSetValueStep: () -> Void
        @Binding var typeTextInput: String
        @Binding var recordingError: String?
        @Binding var showSaveSheet: Bool
        let recordedSteps: [MacroStep]
        let onChooseAction: (MacroRecordingAction, RipulElementTap) -> Void
        let onCommitTypeStep: () -> Void
        let onSaveMacro: (RipulMacro) -> Void
        let onDiscardRecording: () -> Void

        func body(content: Content) -> some View {
            content
                .ripulConfirmationDialog(
                    pendingRecordTap.map { "Record a step for \(MacroRecorder.describeTarget($0.view))" } ?? "",
                    isPresented: Binding(get: { pendingRecordTap != nil }, set: { if !$0 { pendingRecordTap = nil } }),
                    titleVisibility: .visible
                ) {
                    if let tap = pendingRecordTap {
                        // Only offer actions this element can actually take.
                        // Listing "Set value" on something with no value-bearing
                        // control just produces a refusal the user has to read.
                        ForEach(MacroRecordingAction.allCases.filter {
                            $0 != .setValue
                                || ScreenActuationEngine.hasValueControl(at: tap.actionableView ?? tap.targetView)
                        }, id: \.self) { action in
                            Button(action.rawValue) { onChooseAction(action, tap) }
                        }
                    }
                    Button("Cancel", role: .cancel) { pendingRecordTap = nil }
                }
                .ripulAlert("Text to type", isPresented: $showTypeTextAlert) {
                    TextField("Use {{name}} for a value the agent fills in", text: $typeTextInput)
                    Button("Record") { onCommitTypeStep() }
                    Button("Cancel", role: .cancel) { pendingRecordTap = nil; typeTextInput = "" }
                } message: {
                    Text("This is typed into the field now, and replayed exactly the same way later.")
                }
                .ripulAlert("Value to set", isPresented: $showSetValueAlert) {
                    TextField("09:00 · 2026-08-02 09:00 · on · {{name}}", text: $typeTextInput)
                    Button("Record") { onCommitSetValueStep() }
                    Button("Cancel", role: .cancel) { pendingRecordTap = nil; typeTextInput = "" }
                } message: {
                    Text("Set on the control now, and replayed the same way later. "
                        + "Dates accept ISO8601, \"yyyy-MM-dd HH:mm\" or a bare \"HH:mm\".")
                }
                .ripulAlert("Couldn't record that step", isPresented: Binding(get: { recordingError != nil }, set: { if !$0 { recordingError = nil } })) {
                    // The message carries the actuation trace, which is the
                    // whole diagnosis and far too long to retype off a phone
                    // screen — every hand-copied report so far arrived with
                    // characters mangled.
                    Button("Copy") {
                        UIPasteboard.general.string = recordingError ?? ""
                        recordingError = nil
                    }
                    Button("OK", role: .cancel) { recordingError = nil }
                } message: {
                    Text(recordingError ?? "")
                }
                .ripulSheet(isPresented: $showSaveSheet) {
                    MacroSaveSheet(steps: recordedSteps, onSave: onSaveMacro, onDiscard: onDiscardRecording)
                }
        }
    }

    /// Live-executes the chosen action (the dogfooding step — the developer's
    /// app actually responds) and appends the resulting step, or surfaces why
    /// it couldn't be recorded instead of silently dropping it.
    private func chooseRecordingAction(_ action: MacroRecordingAction, for tap: RipulElementTap) {
        guard selectedTab != .edit, isRecording else { return }
        pendingRecordTap = nil
        if action == .setValue {
            // Same deferral as `.type`: the value alert can only present after
            // the chooser dialog has dismissed, and the target has to survive
            // until then.
            typeTextTarget = tap.actionableView ?? tap.targetView
            typeTextInput = ""
            showSetValueAlert = true
            return
        }
        if action == .type {
            // Deferred: the alert needs to be presented AFTER this dialog
            // dismisses, and it needs the target view kept around.
            // The ACTIONABLE view, for the same reason the tap path uses it:
            // `tap.view` is the token anchor — a 0.01-alpha stamp with no text
            // input anywhere beneath it, which is exactly the "no text input at
            // or below it" refusal. Fixing the tap consumers and leaving this
            // one behind is how the same bug came back wearing a different hat.
            typeTextTarget = tap.actionableView ?? tap.targetView
            typeTextInput = ""
            showTypeTextAlert = true
            return
        }
        // `tap.point` is the whole reason this presses the right thing: see
        // MacroRecorder.record. Recording without it pressed the centre of the
        // island instead of the row under the finger.
        // `targetView`, not `view`: the payload's `view` is deliberately the
        // token anchor so a host's theme action reads the same element the Edit
        // tab does — that contract stays. Recording wants the element that was
        // SELECTED and can actually be pressed, which is `targetView`.
        guard let result = MacroRecorder.record(action, on: tap.actionableView ?? tap.targetView,
                                                at: tap.point) else {
            recordingError = "\(action.rawValue) isn't available for \(MacroRecorder.describeTarget(tap.targetView))."
            return
        }
        if let error = result.error {
            recordingError = error
        } else {
            recordedSteps = MacroRecordingAssembly.appending(result.step, to: recordedSteps,
                                                             autoPauseSeconds: autoPauseSeconds)
        }
    }

    private func commitSetValueStep() {
        guard selectedTab != .edit, isRecording, let view = typeTextTarget else { return }
        defer { typeTextTarget = nil; typeTextInput = "" }
        guard let result = MacroRecorder.record(.setValue, on: view, typedText: typeTextInput) else { return }
        if let error = result.error {
            recordingError = error
        } else {
            recordedSteps = MacroRecordingAssembly.appending(result.step, to: recordedSteps,
                                                             autoPauseSeconds: autoPauseSeconds)
        }
    }

    private func commitTypeStep() {
        guard selectedTab != .edit, isRecording, let view = typeTextTarget else { return }
        defer { typeTextTarget = nil; typeTextInput = "" }
        guard let result = MacroRecorder.record(.type, on: view, typedText: typeTextInput) else { return }
        if let error = result.error {
            recordingError = error
        } else {
            recordedSteps = MacroRecordingAssembly.appending(result.step, to: recordedSteps,
                                                             autoPauseSeconds: autoPauseSeconds)
        }
    }

    private func navigateUp() { session.up() }
    private func navigateBack() { session.back() }
    private func selectView(_ view: UIView) { session.selectView(view) }

}

// MARK: - Edit hand-off (View Explorer → coding agent)

/// A structured "make this change" intent produced by the View Explorer and
/// carried to the Ripul app over a `ripul://edit?p=<base64url(JSON)>` deep link.
/// Lives in the SDK so the sender (any consuming app's explorer) and the receiver
/// (the Ripul app, which imports RipulAgent) share one definition — URL-only, no
/// app-group/shared-team coupling, so it works for any third-party consumer.
public struct RipulEditIntent: Codable {
    public struct Target: Codable {
        public var app: String?
        public var controller: String?
        public var container: String?
        public var property: String?
        public var className: String
        public var text: String?
        public var accessibilityId: String?
        public var storyboard: String?
        public var vcChain: [String]?
    }
    /// One property change. `property` is a stable key ("text", "backgroundColor",
    /// "textColor", "tintColor", "alpha", "cornerRadius", "fontSize", "hidden").
    public struct Edit: Codable {
        public var property: String
        public var from: String?
        public var to: String?
        public init(property: String, from: String?, to: String?) {
            self.property = property; self.from = from; self.to = to
        }
    }
    public var v: Int = 1
    public var target: Target
    public var edits: [Edit]?        // nil/empty = "discuss this element", no concrete change yet
    public var sessionId: String?    // target an existing Ripul chat; nil = Ripul decides/asks
    public var callback: String?     // consuming app's back-channel URL (e.g. "WAC://ripul-session")

    public init(v: Int = 1, target: Target, edits: [Edit]? = nil,
                sessionId: String? = nil, callback: String? = nil) {
        self.v = v; self.target = target; self.edits = edits
        self.sessionId = sessionId; self.callback = callback
    }

    /// A ready-to-run instruction for the coding CLI on the developer's machine.
    public func prompt() -> String {
        let loc: String = {
            if let p = target.property { return " (held by `\(p)`)" }
            if let c = target.container { return " inside `\(c)`" }
            if let vc = target.controller { return " in `\(vc)`" }
            return ""
        }()
        let appPart = target.app.map { " in the \($0) codebase" } ?? ""
        let element = "the \(target.className)\(loc)\(appPart)"
        if let edits, !edits.isEmpty {
            let lines = edits
                .map { "- \($0.property): \"\($0.from ?? "?")\" → \"\($0.to ?? "?")\"" }
                .joined(separator: "\n")
            return "Apply these changes to \(element) and update the source to match — text is "
                + "usually a storyboard/code literal; visual properties may be set in code or a "
                + "shared style, so locate them via the property/controller:\n\(lines)"
        }
        // No concrete change yet — anchor a discussion to this element; the
        // developer completes the request in the composer before sending.
        let current = target.text.map { " Its current text is \"\($0)\"." } ?? ""
        return "I'm looking at \(element).\(current) "
            + "Find it in source via the property/controller, then make this change: "
    }
}

public enum RipulEditHandoff {
    public static let scheme = "ripul"
    public static let host = "edit"
    public static let chooseHost = "choose"

    /// The consuming app sets this to its own callback URL (e.g.
    /// "WAC://ripul-session") so Ripul can report back which chat the user picked.
    /// nil → no chooser/callback flow (Ripul just starts a new chat).
    public static var callbackURLString: String?

    // Remembered target chat — SDK-owned, UserDefaults-backed. The explorer puts
    // `targetSessionId` on every intent; the host's callback handler calls
    // `rememberSession(...)` once the user picks a chat in Ripul. "Until cleared".
    private static let targetIdKey = "ripul.edit.targetSessionId"
    private static let targetTitleKey = "ripul.edit.targetSessionTitle"
    public static var targetSessionId: String? { UserDefaults.standard.string(forKey: targetIdKey) }
    public static var targetSessionTitle: String? { UserDefaults.standard.string(forKey: targetTitleKey) }
    /// Posted when the remembered target changes, so the explorer button can refresh
    /// (e.g. after the user picks a chat in Ripul and returns to the consuming app).
    public static let targetChangedNotification = Notification.Name("ripul.edit.targetSessionChanged")
    public static func rememberSession(id: String, title: String?) {
        UserDefaults.standard.set(id, forKey: targetIdKey)
        if let title { UserDefaults.standard.set(title, forKey: targetTitleKey) }
        else { UserDefaults.standard.removeObject(forKey: targetTitleKey) }
        NotificationCenter.default.post(name: targetChangedNotification, object: nil)
    }
    public static func clearSession() {
        UserDefaults.standard.removeObject(forKey: targetIdKey)
        UserDefaults.standard.removeObject(forKey: targetTitleKey)
        NotificationCenter.default.post(name: targetChangedNotification, object: nil)
    }

    /// Parse a callback URL (`<scheme>://…?id=…&title=…`) into (id, title).
    public static func sessionFromCallback(_ url: URL) -> (id: String, title: String?)? {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let id = comps.queryItems?.first(where: { $0.name == "id" })?.value, !id.isEmpty
        else { return nil }
        return (id, comps.queryItems?.first(where: { $0.name == "title" })?.value)
    }

    /// Ask Ripul to present its chat chooser; it calls back to `callbackURLString`
    /// with the chosen chat. No-op if the host hasn't set a callback URL.
    @MainActor
    public static func chooseSession() {
        guard let cb = callbackURLString,
              var comps = URLComponents(string: "\(scheme)://\(chooseHost)") else { return }
        comps.queryItems = [URLQueryItem(name: "cb", value: cb)]
        guard let url = comps.url else { return }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    /// Build the `ripul://edit?p=…` deep link (base64url-encoded JSON).
    public static func makeURL(_ intent: RipulEditIntent) -> URL? {
        guard let data = try? JSONEncoder().encode(intent) else { return nil }
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = host
        comps.queryItems = [URLQueryItem(name: "p", value: b64)]
        return comps.url
    }

    /// Decode an intent from an incoming `ripul://edit` URL (receiver side).
    public static func decode(from url: URL) -> RipulEditIntent? {
        guard url.scheme == scheme, url.host == host,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let p = comps.queryItems?.first(where: { $0.name == "p" })?.value else { return nil }
        var b64 = p.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64) else { return nil }
        return try? JSONDecoder().decode(RipulEditIntent.self, from: data)
    }

    /// Open the Ripul app with the intent. Falls back to copying the URL to the
    /// pasteboard if the Ripul app isn't installed to handle the scheme.
    @MainActor
    public static func send(_ intent: RipulEditIntent, fallbackToPasteboard: Bool = true) {
        guard let url = makeURL(intent) else { return }
        UIApplication.shared.open(url, options: [:]) { ok in
            if !ok && fallbackToPasteboard { UIPasteboard.general.string = url.absoluteString }
        }
    }
}

// MARK: - UIColor hex helper

extension UIColor {
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        if a < 1 {
            return String(format: "#%02X%02X%02X (%.0f%%)", Int(r * 255), Int(g * 255), Int(b * 255), a * 100)
        }
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

extension Color {
    /// Parse a `#RRGGBB` / `RRGGBB` hex into a SwiftUI Color for token swatches. nil on malformed
    /// input (any trailing "(NN%)" alpha suffix from `hexString` is tolerated — only the 6 hex
    /// digits are read).
    init?(ripulHex hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        s = String(s.prefix(6))
        guard s.count == 6, let rgb = UInt64(s, radix: 16) else { return nil }
        self.init(red: Double((rgb & 0xFF0000) >> 16) / 255,
                  green: Double((rgb & 0x00FF00) >> 8) / 255,
                  blue: Double(rgb & 0x0000FF) / 255)
    }
}

#else
// macOS no-op — uiKitIdentifier is used in Shared/ code but the UIKit-based
// implementation only compiles on iOS. On macOS we just pass through.
import SwiftUI

public extension View {
    func uiKitIdentifier(_ identifier: String) -> some View {
        self.accessibilityIdentifier(identifier)
    }
}
#endif
