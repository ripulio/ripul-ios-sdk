import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Built-in `NativeTool`s that let the dev-console agent ACT on the host app's
/// screen, closing the loop `inspect_screen` opened: tap buttons, type into
/// fields, scroll containers — addressed by the same accessibility id /
/// uiKitIdentifier / visible text the inspector returns.
///
/// Registration: `RipulAgentConsole`'s built-ins, so any host embedding the
/// console gets them. They exclude the dev-assistant overlay window exactly
/// like `InspectScreenTool` (the agent drives the HOST app, never itself).
///
/// Addressing model (for hosts with poor markup): XPath's addressing model
/// with JSON syntax, no string DSL. Every predicate ANDs together; `within`
/// anchors the search to a container's subtree ("the button inside the row
/// whose text contains 'Alice'"); nested duplicates (a button AND the label
/// inside it) collapse to the container; disjoint multi-matches fail with a
/// candidate list instead of silently tapping the first. `nth` is the
/// last-resort positional predicate.
///
/// Actuation order for taps (all public API first):
/// 1. `UIControl.sendActions(for: .touchUpInside)` — UIKit buttons/controls.
/// 2. `accessibilityActivate()` on the matching accessibility ELEMENT inside
///    the matched view — SwiftUI Buttons/rows expose their press on the
///    element (an `AccessibilityNode`), never on any UIView, so this is the
///    sanctioned route that presses them.
/// 3. `accessibilityActivate()` up the superview chain — the same hook for
///    UIKit views that implement it directly.
/// 4. Fire an attached `UITapGestureRecognizer`'s targets, read via the ObjC
///    runtime (`class_getInstanceVariable` + ivar loads). DEV-ONLY private
///    introspection — but NEVER via KVC: `UIGestureRecognizerTarget` is not
///    KVC-compliant for its SEL-typed `_action` ivar, and `value(forKey:)`
///    throws `NSUnknownKeyException` straight through Swift, killing the
///    host app. Runtime ivar reads return nil instead of throwing. NEVER
///    fires recognizers attached to scroll containers (UITableView/
///    UICollectionView/UIScrollView): those compute the target row from the
///    recognizer's STALE location — firing one selects whatever row sits at
///    that point (typically the top of the list) and reads as success, so
///    path 5 never runs.
/// 5. Container selection — walk to the nearest UITableViewCell /
///    UICollectionViewCell and drive the owning container's delegate
///    `didSelect` call (public API). Covers the case where NO touch
///    semantics live on the element at all: the table/collection owns the
///    tap. Broadest fallback, so it runs last.
// MARK: - Element lookup (shared walker)
//
// `ScreenElementFinder`'s pure predicate-matching core (this declaration) is
// deliberately UNGATED — no UIKit dependency, so it compiles and is testable
// under plain `swift test` on macOS, where `canImport(UIKit)` is false and
// the `#if canImport(UIKit)` extension below (everything that actually walks
// a live `UIView` tree) compiles out entirely. See `ScreenElementFinderTests`
// (`RipulAgentTests`) for the pure-logic pins this split exists to enable.

/// Internal (not private) so `WaitForElementTool` can poll the same walker.
package enum ScreenElementFinder {
    /// A predicate set: every non-nil predicate must match (AND). `nth` is not
    /// a predicate — it's a post-filter ordinal applied after collapse.
    struct Query {
        var id: String?
        var text: String?
        var role: String?
        var className: String?
        var nth: Int?

        var hasAnyPredicate: Bool {
            [id, text, role, className].contains { $0?.isEmpty == false }
        }
    }

    /// A candidate's queryable facts, decoupled from `UIView`.
    struct ElementFacts: Equatable {
        let id: String?
        let text: String?
        let role: String?
        let className: String?
    }

    /// The AND-predicate match itself — pure, no UIView. `viewMatches` (the
    /// UIKit-gated extension below) is the only caller that extracts facts
    /// from a live view; every other predicate rule lives here so it's tested
    /// once and used everywhere.
    static func matches(_ facts: ElementFacts, _ q: Query) -> Bool {
        if let id = q.id, !id.isEmpty {
            guard let fid = facts.id, fid == id || fid.caseInsensitiveCompare(id) == .orderedSame else { return false }
        }
        if let text = q.text, !text.isEmpty {
            guard let ftext = facts.text, ftext.range(of: text, options: .caseInsensitive) != nil else { return false }
        }
        if let role = q.role, !role.isEmpty {
            guard let frole = facts.role, frole.caseInsensitiveCompare(role) == .orderedSame else { return false }
        }
        if let cls = q.className, !cls.isEmpty {
            guard let fcls = facts.className, fcls.range(of: cls, options: .caseInsensitive) != nil else { return false }
        }
        return true
    }

    /// The pure algorithmic core of `collapseToOutermost`: drop any item whose
    /// ANCESTOR is also present in the set, keeping the outermost of each
    /// lineage. `isAncestor(a, b)` means "a is an ancestor of b" — the filter
    /// drops `item` when some `other` in the set is `item`'s ancestor. Generic
    /// (no `UIView`) so the algorithm itself is unit-testable under plain
    /// `swift test`.
    static func collapseToOutermost<T>(_ items: [T], isSame: (T, T) -> Bool, isAncestor: (T, T) -> Bool) -> [T] {
        items.filter { item in
            !items.contains { other in !isSame(other, item) && isAncestor(other, item) }
        }
    }
}

#if canImport(UIKit)

/// Everything that actually walks a live `UIView` tree — gated because
/// `UIApplication`/`UIView`/`UIWindow` don't exist outside `canImport(UIKit)`.
/// The pure predicate/collapse core these methods build on lives in the
/// ungated declaration above.
@MainActor
extension ScreenElementFinder {
    struct Match {
        let view: UIView
        let window: UIWindow
        let id: String?
        let text: String?
        /// Set when the match came from an accessibility ELEMENT published by
        /// `view` rather than from `view` itself — SwiftUI's
        /// `.accessibilityIdentifier` lands on the element, and the element's
        /// host is routinely the whole island. In window coordinates.
        ///
        /// Consumers must prefer it over the view's frame for anything
        /// spatial: aiming at the centre of a 440x894 island is the exact
        /// misfire that made eleven conformance runs report "unreachable" for
        /// a control that was sitting right there.
        var elementFrame: CGRect? = nil

        /// The frame this match denotes, in window coordinates — the element's
        /// when it has one, else the view's.
        var effectiveFrame: CGRect {
            elementFrame ?? view.convert(view.bounds, to: window)
        }
    }

    /// The window actuation drives: the HOST's, never SDK chrome.
    package static func hostWindow() -> UIWindow? {
        RipulChrome.appWindow()
    }

    /// The identity ladder: UIKit accessibilityIdentifier (WAC's
    /// `<screen>.<element>`), then a uiKitIdentifier stamp, then a SwiftUI
    /// accessibility-tree id.
    static func identifier(of view: UIView) -> String? {
        var vid = ownAccessibilityIdentifier(of: view)
        if vid?.isEmpty ?? true { vid = UIKitIdentifierRegistry.shared.identifier(for: view) }
        if vid?.isEmpty ?? true { vid = InspectedView.accessibilityIdInTree(view) }
        return (vid?.isEmpty == false) ? vid : nil
    }

    /// `accessibilityIdentifier`, but only when the view actually OWNS it.
    ///
    /// SwiftUI applies `.accessibilityIdentifier` (and therefore
    /// `.uiKitIdentifier`) to a whole subtree: every descendant UIView ends up
    /// carrying the island's identifier as its own property. WAC's notes field
    /// reported `addShift.notes.root` — the PANEL's id — in place of the
    /// `addShift.notes.field` its own code had set, intermittently, depending
    /// on when SwiftUI last re-rendered. Acted on as identity, that sent the
    /// actuation ladder climbing to the panel and collapsing it.
    ///
    /// An id shared with an ancestor was inherited FROM that ancestor and names
    /// it, not this view. The outermost view carrying a given id owns it;
    /// everything below has borrowed it. Bounded climb — an id is only
    /// interesting relative to nearby structure.
    static func ownAccessibilityIdentifier(of view: UIView) -> String? {
        guard let id = view.accessibilityIdentifier, !id.isEmpty else { return nil }
        var ancestor = view.superview
        var hops = 0
        while let cur = ancestor, hops < 12 {
            if cur.accessibilityIdentifier == id { return nil }   // inherited
            ancestor = cur.superview
            hops += 1
        }
        return id
    }

    /// Whether `view`'s identifier came from an ancestor rather than itself —
    /// surfaced in the explorer readout so a borrowed id is visible as such
    /// rather than read as the element's own name.
    static func hasInheritedIdentifier(_ view: UIView) -> Bool {
        (view.accessibilityIdentifier?.isEmpty == false) && ownAccessibilityIdentifier(of: view) == nil
    }

    /// The first non-empty `UILabel.text` in `view`'s subtree — the label a
    /// composite control contains (a tab-bar button's title, an icon-button's
    /// caption). Bounded depth, skips hidden/faded branches. Used by
    /// `contentText` for controls only, never for plain containers — a
    /// UITableViewCell whose row contains "Delete" must NOT itself match the
    /// text, or collapse-to-outermost would hand the tap to the row instead
    /// of the button inside it.
    static func descendantLabelText(of view: UIView, maxDepth: Int = 4) -> String? {
        guard maxDepth > 0 else { return nil }
        for sub in view.subviews where !sub.isHidden && sub.alpha > 0.01 {
            if let label = sub as? UILabel, let text = label.text, !text.isEmpty {
                return text
            }
            if let found = descendantLabelText(of: sub, maxDepth: maxDepth - 1) {
                return found
            }
        }
        return nil
    }

    /// Text a view "contains" for matching purposes — XPath's `contains(.)`
    /// predicate: the view's own text content, and for a UIControl (which is
    /// an interactive container, never a passive row) the label text inside
    /// it. Non-controls keep own-text-only semantics, deliberately — see
    /// `descendantLabelText`.
    static func contentText(of view: UIView) -> String? {
        if let own = InspectedView.textContent(of: view), !own.isEmpty { return own }
        if view is UIControl { return descendantLabelText(of: view) }
        // A SwiftUI island has no text a UIKit walk can see: `Text` does not
        // render into a UILabel, so every view inside a hosting view is
        // textless and a text query could never match one. SwiftUI publishes
        // that text in the ACCESSIBILITY tree instead, so for a hosting view
        // the queryable text is its accessibility labels. Matching the island
        // is enough to actuate correctly — `performTap` narrows to the right
        // element inside it by the same label (path 2).
        if isHostingView(view) { return accessibilityLabelText(of: view) }
        return nil
    }

    /// A SwiftUI hosting view — the boundary of one SwiftUI island in a UIKit
    /// hierarchy. Matched by class name because the type is private to SwiftUI.
    static func isHostingView(_ view: UIView) -> Bool {
        String(describing: type(of: view)).contains("HostingView")
    }

    /// Every accessibility label published under `view`, joined. Used as the
    /// text fact for a SwiftUI island (see `contentText`).
    static func accessibilityLabelText(of view: UIView, limit: Int = 60) -> String? {
        var labels: [String] = []
        func visit(_ obj: NSObject, depth: Int) {
            if depth > 40 || labels.count >= limit { return }
            if obj.isAccessibilityElement,
               let l = obj.accessibilityLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
               !l.isEmpty {
                labels.append(l)
            }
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
            if let v = obj as? UIView {
                for sub in v.subviews where !sub.isHidden && sub.alpha > 0.01 { visit(sub, depth: depth + 1) }
            }
        }
        visit(view, depth: 0)
        return labels.isEmpty ? nil : labels.joined(separator: " ")
    }

    /// Like `contentText(of:)`, but for a SwiftUI `HostingView` returns a label
    /// only when the hosting subtree exposes a single labelled accessibility
    /// element. A root hosting container with dozens of elements otherwise joins
    /// 60 labels into a string that no single leaf can match, while forcing every
    /// `findAccessibilityElement` rung to walk the whole island on each drag step.
    static func singleElementMatchText(of view: UIView) -> String? {
        if let own = InspectedView.textContent(of: view), !own.isEmpty { return own }
        if view is UIControl { return descendantLabelText(of: view) }
        guard isHostingView(view) else { return nil }
        var singleLabel: String?
        var labelledCount = 0
        var budget = 160
        func visit(_ obj: NSObject, depth: Int) {
            if depth > 40 || labelledCount > 1 || budget <= 0 { return }
            budget -= 1
            if obj.isAccessibilityElement,
               let l = obj.accessibilityLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
               !l.isEmpty {
                labelledCount += 1
                if labelledCount == 1 { singleLabel = l }
                if labelledCount > 1 { return }
            }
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
                for c in children {
                    visit(c, depth: depth + 1)
                    if labelledCount > 1 || budget <= 0 { return }
                }
                return
            }
            if let v = obj as? UIView {
                for sub in v.subviews where !sub.isHidden && sub.alpha > 0.01 {
                    visit(sub, depth: depth + 1)
                    if labelledCount > 1 || budget <= 0 { return }
                }
            }
        }
        visit(view, depth: 0)
        return labelledCount == 1 ? singleLabel : nil
    }

    /// Find elements by accessibility id (exact, then case-insensitive) or
    /// visible text (case-insensitive substring). Returns in walk (z) order.
    /// Kept for simple id/text lookups (wait_for_element polls); the actuation
    /// tools use the predicate-based `find(_:within:)` below.
    /// Matches ranked MOST SPECIFIC FIRST, which for a shared identifier means
    /// the control rather than the scaffolding that adopted its name.
    ///
    /// An identifier propagates in BOTH directions and tree position cannot tell
    /// you which. SwiftUI pushes a `.uiKitIdentifier` DOWN onto descendants, so
    /// there the outermost view is the owner — that is the rule 0.7.53 encoded.
    /// UIKit hosting containers adopt their content's identifier UPWARD, so
    /// there the outermost view is a full-screen wrapper and the innermost is
    /// the owner. Six views carried `ripul.conformance.uikit.button`, the
    /// outermost being a 440x894 UIViewControllerWrapperView; taking the first
    /// match aimed the reticule at the middle of the SCREEN, 254pt below the
    /// 408x44 button. Every rung then correctly reported nothing actionable
    /// there, including hitTest.
    ///
    /// So rank by what the view IS, not where it sits: a control or a view with
    /// its own text beats a container, and a tight frame beats a loose one. Both
    /// propagation directions land on the same answer under that rule.
    static func find(id: String?, text: String?) -> [Match] {
        guard let window = hostWindow() else { return [] }
        // The window — presented content is a sibling of the root controller's
        // view, not a descendant. See `find(_:within:)`.
        let root: UIView = window
        var matches: [Match] = []
        walk(root) { view in
            // Match WITHOUT the ownership suppression, but with the FULL
            // identity ladder. `identifier(of:)` does two separable things:
            // (a) suppresses a borrowed id — right for display, fatal for
            // lookup (it hides exactly the innermost view that owns the name
            // when propagation ran upward); (b) falls back to the
            // `.uiKitIdentifier` registry stamp and the accessibility-tree id
            // — and those are the ONLY carriers a SwiftUI `Button`/`Toggle`
            // has, because SwiftUI's `.accessibilityIdentifier` lands on the
            // accessibility element, not on any UIView property. Dropping (a)
            // and (b) together made every `.uiKitIdentifier`-stamped SwiftUI
            // control unfindable by id — six conformance rows reported
            // not-on-screen while provably on screen. Keep the ladder, drop
            // only the suppression.
            var vid = view.accessibilityIdentifier
            if vid?.isEmpty ?? true { vid = UIKitIdentifierRegistry.shared.identifier(for: view) }
            if vid?.isEmpty ?? true { vid = InspectedView.accessibilityIdInTree(view) }
            let vtext = InspectedView.textContent(of: view)
            if let id, !id.isEmpty, let vid, !vid.isEmpty {
                if vid == id || vid.caseInsensitiveCompare(id) == .orderedSame {
                    matches.append(Match(view: view, window: window, id: vid, text: vtext))
                }
            } else if let text, !text.isEmpty, let vtext, !vtext.isEmpty,
                      vtext.range(of: text, options: .caseInsensitive) != nil {
                matches.append(Match(view: view, window: window, id: vid, text: vtext))
            }
        }

        // The CONTAINMENT rung — a STRICT FALLBACK, and it has to be.
        //
        // The rungs above all ask "what is THIS view's id?" — a projection.
        // For a SwiftUI control identified with a plain
        // `.accessibilityIdentifier` the id exists only on the accessibility
        // ELEMENT, whose host is the whole island, so the projection answers
        // with whichever element comes first and never the one being looked
        // up. Measured: the plain-id Button was unfindable by id while
        // `wait_for_element text=` located the same row in 7ms. That breaks
        // `tap_element id=`, `wait_for_element id=` and macro replay by id for
        // any client that never imported `.uiKitIdentifier`.
        //
        // Running it INLINE alongside the view rungs — the first cut — was a
        // regression, and the sweep caught it: coverage fell 12→8. Published
        // elements outranked the correct, tighter view match (blanket
        // specificity 3), and sorting by ascending area put ZERO-area elements
        // first, so three UIKit rows that had passed reported `not-on-screen`
        // and the split control re-resolved to (0,0 440×956) — the whole
        // screen — which silently broke the anchor proof by making every point
        // "inside" it.
        //
        // So: only consult it when the view planes found NOTHING, and refuse a
        // degenerate frame. A rung that adds reach must never be able to
        // outrank a correct answer — the same locality lesson as path 2d, in a
        // different plane.
        if matches.isEmpty, let id, !id.isEmpty {
            walk(root) { view in
                guard matches.isEmpty, isHostingView(view),
                      let el = accessibilityElement(withId: id, in: view) else { return }
                let f = windowRect(fromScreen: el.accessibilityFrame, in: window)
                guard f.width > 0, f.height > 0 else { return }
                matches.append(Match(view: view, window: window, id: id,
                                     text: el.accessibilityLabel ?? InspectedView.textContent(of: view),
                                     elementFrame: f))
            }
        }
        // Most specific first. Stable, so equally-specific matches keep tree
        // order and an `nth` selector still means what it meant.
        return matches.enumerated()
            .sorted { a, b in
                let sa = specificity(of: a.element), sb = specificity(of: b.element)
                if sa != sb { return sa > sb }
                // The ELEMENT's frame when the match came from one — ranking a
                // published element by its island's bounds would sort the
                // tightest answer last, since the island is the whole screen.
                let ra = a.element.effectiveFrame, rb = b.element.effectiveFrame
                let fa = ra.width * ra.height, fb = rb.width * rb.height
                if fa != fb { return fa < fb }
                return a.offset < b.offset
            }
            .map(\.element)
    }

    /// Screen space → window space. UIKit publishes only the forward direction
    /// (`UIAccessibility.convertToScreenCoordinates`), so the inverse goes
    /// through the screen's fixed coordinate space, which is what an
    /// `accessibilityFrame` is expressed in. Falls back to the rect unchanged
    /// when there is no scene to ask — for a full-screen window the two spaces
    /// coincide, so that degrades to correct rather than to nonsense.
    static func windowRect(fromScreen rect: CGRect, in window: UIWindow) -> CGRect {
        guard let space = window.windowScene?.screen.fixedCoordinateSpace else { return rect }
        return window.convert(rect, from: space)
    }

    /// The accessibility element published under `view` carrying exactly `id`.
    ///
    /// The containment question — deliberately NOT
    /// `InspectedView.accessibilityIdInTree`, which projects a view to its
    /// FIRST element id and therefore cannot answer "is the one I'm looking
    /// for in here?". Walks both SwiftUI exposures (the `accessibilityElements`
    /// array and the container protocol) plus subviews, bounded the same way
    /// the actuation engine's element walk is.
    static func accessibilityElement(withId id: String, in view: UIView) -> NSObject? {
        var seen = Set<ObjectIdentifier>()
        var visited = 0
        func visit(_ obj: NSObject, depth: Int) -> NSObject? {
            if depth > 40 || visited > 400 { return nil }
            guard seen.insert(ObjectIdentifier(obj)).inserted else { return nil }
            visited += 1
            if let eid = InspectedView.objectAccessibilityIdentifier(obj),
               eid == id || eid.caseInsensitiveCompare(id) == .orderedSame {
                return obj
            }
            var children: [NSObject] = []
            if let els = obj.accessibilityElements as? [NSObject] {
                children = els
            } else {
                let n = obj.accessibilityElementCount()
                if n > 0 && n != NSNotFound {
                    for i in 0..<n { if let e = obj.accessibilityElement(at: i) as? NSObject { children.append(e) } }
                }
            }
            for c in children { if let hit = visit(c, depth: depth + 1) { return hit } }
            if let v = obj as? UIView {
                for sub in v.subviews where !sub.isHidden && sub.alpha > 0.01 {
                    if let hit = visit(sub, depth: depth + 1) { return hit }
                }
            }
            return nil
        }
        return visit(view, depth: 0)
    }

    /// How strongly a view claims to BE the thing an identifier names. A control
    /// is the thing; a view with its own text is probably the thing; a hosting
    /// container that merely adopted the name is not.
    private static func specificity(of match: Match) -> Int {
        // A published element carrying the exact id IS the thing, however
        // anonymous its host island looks from the view tree.
        if match.elementFrame != nil { return 3 }
        let view = match.view
        if view is UIControl { return 3 }
        if view is UITextInput { return 3 }
        if let t = InspectedView.textContent(of: view), !t.isEmpty { return 2 }
        if view.isAccessibilityElement { return 1 }
        return 0
    }

    private static func walk(_ view: UIView, _ visit: (UIView) -> Void) {
        if view.isHidden || view.alpha < 0.01 { return }
        if let window = view as? UIWindow,
           window.accessibilityIdentifier == RipulInspection.excludedOverlayWindowIdentifier { return }
        visit(view)
        for sub in view.subviews { walk(sub, visit) }
    }

    /// Resolve a snapshot handle from the last `inspect_screen`. `mode` picks
    /// the staleness rule: actuation refuses handles older than the last
    /// mutation; observation only needs the view alive and on screen.
    enum HandleMode { case actuation, observation }

    static func resolveHandle(_ handle: String, mode: HandleMode) -> Match? {
        let entry = mode == .actuation
            ? ScreenSnapshotStore.shared.resolveForActuation(handle)
            : ScreenSnapshotStore.shared.resolveForObservation(handle)
        guard let entry, let window = entry.view.window ?? hostWindow() else { return nil }
        return Match(view: entry.view, window: window, id: entry.id, text: entry.text)
    }

    /// Standard error for a handle that didn't resolve under actuation rules —
    /// distinguishes "never heard of it" from "the screen moved on".
    static func staleHandleError(_ handle: String) -> [String: Any] {
        if ScreenSnapshotStore.shared.contains(handle) {
            return ["success": false,
                    "error": "Handle '\(handle)' is stale — its element moved, changed or left the screen since this snapshot. Run inspect_screen for fresh handles, or wait_for_element to observe this exact element."]
        }
        return ["success": false,
                "error": "Unknown handle '\(handle)'. Handles come from the most recent inspect_screen result (older ones go stale)."]
    }

    // MARK: Predicate queries (XPath addressing model, JSON syntax)

    /// The role vocabulary the tools match `role:` against. Best-effort:
    /// UIKit class first, then accessibility traits (where SwiftUI's element
    /// traits surface when they propagate to a host view), then a bare
    /// isAccessibilityElement fallback.
    static let roleVocabulary = ["button", "field", "switch", "slider", "segmented", "stepper",
                                 "pageControl", "image", "label", "cell", "list", "scrollView",
                                 "navigationBar", "tabBar", "link", "header", "control", "element"]

    static func role(of view: UIView) -> String? {
        switch view {
        case is UITextField, is UITextView: return "field"
        case is UISwitch: return "switch"
        case is UISlider: return "slider"
        case is UISegmentedControl: return "segmented"
        case is UIStepper: return "stepper"
        case is UIPageControl: return "pageControl"
        case is UIButton: return "button"
        case is UITableViewCell, is UICollectionViewCell: return "cell"
        case is UITableView, is UICollectionView: return "list"
        case is UIScrollView: return "scrollView"
        case is UIImageView: return "image"
        case is UILabel: return "label"
        case is UINavigationBar: return "navigationBar"
        case is UITabBar: return "tabBar"
        case is UIControl: return "control"
        default: break
        }
        let traits = view.accessibilityTraits
        if traits.contains(.button) { return "button" }
        if traits.contains(.link) { return "link" }
        if traits.contains(.searchField) { return "field" }
        if traits.contains(.image) { return "image" }
        if traits.contains(.header) { return "header" }
        if traits.contains(.staticText) { return "label" }
        if view.isAccessibilityElement { return "element" }
        return nil
    }

    /// Predicate search. When `anchor` is given only its subtree is searched
    /// (the anchor itself is excluded — "within X" means an element INSIDE X).
    /// Nested lineages collapse to their OUTERMOST member before returning:
    /// a button and the label inside it are ONE logical target, and the
    /// actuation ladder needs the container (path 1 fires on the UIControl,
    /// not the label inside it). Disjoint survivors are genuine ambiguity.
    static func find(_ query: Query, within anchor: UIView? = nil) -> [Match] {
        guard query.hasAnyPredicate else { return [] }
        guard let window = anchor?.window ?? hostWindow() else { return [] }
        // The WINDOW, not `rootViewController.view`: UIKit puts a modally
        // presented view controller's view in a presentation container that is
        // a SIBLING of the root controller's view, so a walk rooted at the root
        // controller cannot see presented content at all. That is why a
        // recorded tap on a presented menu could never be resolved on replay
        // while the View Explorer could still pick it — the explorer hit-tests
        // the window.
        let root: UIView = anchor ?? window
        var matches: [Match] = []
        walk(root) { view in
            if let anchor, view === anchor { return }
            if viewMatches(view, query) {
                matches.append(Match(view: view, window: window,
                                     id: identifier(of: view), text: InspectedView.textContent(of: view)))
            }
        }
        // A SwiftUI anchor's text and controls live in its accessibility tree, not in
        // subviews, so `within={id:bar}, text:"Done"` found nothing although the bar
        // itself carries "Done". When the subtree has no match, the anchor is the
        // match — the tap ladder then picks the element inside it by text.
        if matches.isEmpty, let anchor, viewMatches(anchor, query) {
            return [Match(view: anchor, window: window,
                          id: identifier(of: anchor), text: InspectedView.textContent(of: anchor))]
        }
        let collapsed = collapseToOutermost(matches)
        guard let wanted = query.id, !wanted.isEmpty else { return collapsed }
        return collapsed.map { preferIdOwner(preferStampHost($0, among: matches, id: wanted), among: matches, id: wanted) }
    }

    /// When the outermost match only BORROWED the id, the element is the view
    /// inside it that owns it.
    ///
    /// A container whose id comes from the accessibility-tree projection
    /// (`accessibilityIdInTree`: the first element published under it) names
    /// its content, not itself. The tab bar showed it: `BarContainer` and its
    /// `ContentView`, 398×62, both reported the Agent tab's
    /// `Workspace.tab.agent`, collapse-to-outermost chose the bar, and with no
    /// control at the bar's own level every rung guessed — a touch at the
    /// bar's centre pressed the Settings tab and reported success, and on
    /// another screen a point rung pressed the Voice row behind the bar.
    /// The `_UITabButton` carrying the id as its own property was a match all
    /// along. Swapped only when the container has neither the property nor a
    /// registry stamp, so the SwiftUI downward propagation (outermost owns,
    /// see `ownAccessibilityIdentifier`) and `preferStampHost` keep their rules.
    static func preferIdOwner(_ outer: Match, among all: [Match], id: String) -> Match {
        let same: (String?) -> Bool = { $0.map { $0.caseInsensitiveCompare(id) == .orderedSame } ?? false }
        guard !same(outer.view.accessibilityIdentifier),
              !same(UIKitIdentifierRegistry.shared.identifier(for: outer.view)) else { return outer }
        let owners = all.filter { m in
            m.view !== outer.view && m.view.isDescendant(of: outer.view) && same(m.view.accessibilityIdentifier)
        }
        let outermost = collapseToOutermost(owners)
        guard outermost.count == 1, let owner = outermost.first else { return outer }
        let f = owner.effectiveFrame
        lastStampDecision = (lastStampDecision.map { $0 + " " } ?? "")
            + "owner:swapped→\(type(of: owner.view))\(Int(f.width))x\(Int(f.height))(outer=\(type(of: outer.view)))"
        return owner
    }

    /// SwiftUI propagates a `.uiKitIdentifier` UP onto hosting scaffolding as well as
    /// down, so the OUTERMOST view carrying an id can be a whole-bar `_UIInheritedView`
    /// (408×100) while the button it names is 33×18 inside it — and a tap aimed at the
    /// container's centre lands on whatever sits there (a hint label, in the case that
    /// prompted this). The stamp's own host view is registered with exactly the stamped
    /// view's frame whichever way the id propagated, so when one nests inside the
    /// outermost match it is the element; the ladder resolves the control at its point.
    /// What the last id lookup decided about stamps — appended to tap_element's trace so a
    /// wrong target explains itself instead of needing another build to diagnose.
    static var lastStampDecision: String?

    static func preferStampHost(_ outer: Match, among all: [Match], id: String) -> Match {
        let registry = UIKitIdentifierRegistry.shared
        // NOT an early return when the container is itself a registered stamp: the
        // button's own stamp can BE the bar-wide view (the probe listed `bar.add` at the
        // point), and returning it meant the tighter `.label` part was never considered.
        let outerFrame = outer.effectiveFrame
        let outerArea = outerFrame.width * outerFrame.height
        // By FRAME, not ancestry: the stamp host is a sibling of the scaffolding that
        // adopted its id, so `isDescendant` never found it (0.7.140 shipped that way and
        // still tapped the middle of the bar).
        let bounds = outerFrame.insetBy(dx: -1, dy: -1)
        func inside(_ views: [UIView]) -> [(view: UIView, frame: CGRect)] {
            views.compactMap { view in
                guard view !== outer.view, view.window === outer.window else { return nil }
                let frame = view.convert(view.bounds, to: nil)
                return bounds.contains(frame) && frame.width > 0 && frame.height > 0 ? (view, frame) : nil
            }
        }
        func largest(_ stamps: [(view: UIView, frame: CGRect)]) -> (view: UIView, frame: CGRect)? {
            stamps.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        }
        // The element's own stamp — or, failing that, its PART stamps. A SwiftUI Button
        // styled the prescribed way (`.uiKitIdentifier(id)` on the button, `.wacText(id +
        // ".label")` on its label) gets NO geometry of its own: its id lives only on the
        // island's full-width container, and the label's stamp is the one real frame.
        // The largest part inside the container stands for the element.
        // Only stamps TIGHTER than the container count: a Button's own stamp can be as
        // wide as the bar it sits in (the explorer showed `bar.add` stacked between
        // `bar.add.label` and `bar`), and picking it first meant never reaching the part.
        func tighter(_ stamps: [(view: UIView, frame: CGRect)]) -> [(view: UIView, frame: CGRect)] {
            stamps.filter { $0.frame.width * $0.frame.height < outerArea * 0.9 }
        }
        let own = inside(registry.views(withIdentifier: id))
        let parts = inside(registry.views(withIdentifierPrefix: id))
        func size(_ f: CGRect) -> String { "\(Int(f.width))x\(Int(f.height))" }
        let summary = "outer=\(type(of: outer.view))\(size(outerFrame))\(registry.identifier(for: outer.view) != nil ? "(stamp)" : "")"
            + " own=[\(own.map { size($0.frame) }.joined(separator: ","))]"
            + " parts=[\(parts.map { size($0.frame) }.joined(separator: ","))]"
        guard let stamp = largest(tighter(own)) ?? largest(tighter(parts)) else {
            lastStampDecision = "stamp:kept(\(summary))"
            return outer
        }
        lastStampDecision = "stamp:swapped→\(size(stamp.frame))(\(summary))"
        return Match(view: stamp.view, window: outer.window, id: id, text: InspectedView.textContent(of: stamp.view))
    }

    /// UIView → `ElementFacts`, then delegates to the ungated `matches(_:_:)`
    /// (declared above, outside the `canImport(UIKit)` gate) so the predicate
    /// rules themselves are tested once and used everywhere. The text fact
    /// comes from `contentText` — own text, plus descendant label text for
    /// UIControl containers (the `contains(.)` semantics).
    private static func viewMatches(_ view: UIView, _ q: Query) -> Bool {
        let facts = ElementFacts(id: identifier(of: view), text: contentText(of: view),
                                 role: role(of: view), className: String(describing: type(of: view)))
        return matches(facts, q)
    }

    /// Drop any match that has an ANCESTOR also among the matches — e.g. a
    /// button and the label inside it are one logical target, and the
    /// actuation ladder needs the container (path 1 fires on the UIControl,
    /// not the label inside it), so the button (outermost) survives and the
    /// label (its descendant) is dropped. See `find(_:within:)`.
    static func collapseToOutermost(_ matches: [Match]) -> [Match] {
        collapseToOutermost(matches, isSame: { $0.view === $1.view },
                            isAncestor: { ancestor, descendant in descendant.view.isDescendant(of: ancestor.view) })
    }

    /// The multi-match response: instead of silently acting on the first of N
    /// disjoint matches, hand the agent the candidate list (class/role/id/
    /// text/frame) so it can refine with within/role or pick nth next call.
    static func ambiguityError(_ matches: [Match], context: String) -> [String: Any] {
        [
            "success": false,
            "matched": matches.count,
            "error": "\(matches.count) disjoint elements match \(context) — ambiguous. Refine with within/role/id, or pass nth (0-based).",
            "candidates": matches.prefix(10).map { describe($0) },
        ]
    }

    /// Resolve a `within` argument to its anchor view. A nil `within` is a nil
    /// anchor (search the whole screen). The anchor must be UNIQUE after
    /// collapse — an ambiguous anchor makes the whole scoped search
    /// untrustworthy, so it errors with candidates like any ambiguity.
    static func resolveAnchor(_ within: [String: Any]?, mode: HandleMode) -> (anchor: UIView?, error: [String: Any]?) {
        guard let within else { return (nil, nil) }
        var anchorMatches: [Match] = []
        if let ah = within["handle"] as? String, !ah.isEmpty {
            guard let m = resolveHandle(ah, mode: mode) else {
                return (nil, staleHandleError(ah))
            }
            anchorMatches = [m]
        } else {
            let aq = Query(id: within["id"] as? String, text: within["text"] as? String,
                           role: within["role"] as? String, className: within["class"] as? String,
                           nth: within["nth"] as? Int)
            guard aq.hasAnyPredicate else {
                return (nil, ["success": false,
                              "error": "'within' needs at least one predicate (handle/id/text/role/class)."])
            }
            anchorMatches = find(aq)
        }
        if anchorMatches.isEmpty {
            return (nil, ["success": false,
                          "error": "The 'within' anchor matched nothing visible. inspect_screen shows the live tree; off-screen list rows only exist after scrolling."])
        }
        let nth = (within["nth"] as? Int) ?? (anchorMatches.count == 1 ? 0 : -1)
        if nth < 0 {
            return (nil, ambiguityError(anchorMatches, context: "the 'within' anchor"))
        }
        guard nth < anchorMatches.count else {
            return (nil, ["success": false, "matched": anchorMatches.count,
                          "error": "within.nth \(nth) out of range (0..<\(anchorMatches.count))."])
        }
        return (anchorMatches[nth].view, nil)
    }

    enum TargetResolution {
        case target(Match, matchCount: Int)
        case failure([String: Any])
    }

    /// Shared targeting for the actuation tools. Precedence: handle >
    /// (within anchor + AND predicates + nth). `textPredicateKey` lets
    /// type_text match on its `field` arg (its `text` is the text to type).
    static func resolveTarget(args: [String: Any], textPredicateKey: String = "text") -> TargetResolution {
        if let handle = args["handle"] as? String, !handle.isEmpty {
            guard let m = resolveHandle(handle, mode: .actuation) else {
                return .failure(staleHandleError(handle))
            }
            return .target(m, matchCount: 1)
        }

        let (anchor, anchorError) = resolveAnchor(args["within"] as? [String: Any], mode: .actuation)
        if let anchorError { return .failure(anchorError) }

        let q = Query(id: args["id"] as? String, text: args[textPredicateKey] as? String,
                      role: args["role"] as? String, className: args["class"] as? String,
                      nth: args["nth"] as? Int)
        guard q.hasAnyPredicate else {
            return .failure(["success": false,
                             "error": "Provide handle, or id/text/role/class (optionally scoped with within). Run inspect_screen to find elements."])
        }
        var found = find(q, within: anchor)
        // Of several matches, the ones nobody can see don't count: the tab bar
        // is drawn in two layers, and `text:"Settings"` found both tabs, in the
        // same place, and refused as ambiguous. Only narrowed, never emptied.
        if found.count > 1, q.nth == nil {
            let seen = found.filter { ScreenVisibility.isVisible($0.view, in: $0.window) }
            if !seen.isEmpty, seen.count < found.count { found = seen }
        }
        if found.isEmpty {
            return .failure(["success": false,
                             "error": "No element found for that query\(anchor != nil ? " inside the anchor" : ""). inspect_screen shows the live tree; off-screen list rows only exist after scrolling."])
        }
        let nth = q.nth ?? (found.count == 1 ? 0 : -1)
        if nth < 0 {
            return .failure(ambiguityError(found, context: "that query"))
        }
        guard nth < found.count else {
            return .failure(["success": false, "matched": found.count,
                             "error": "nth \(nth) out of range (0..<\(found.count))."])
        }
        return .target(found[nth], matchCount: found.count)
    }

    static func describe(_ m: Match) -> [String: Any] {
        var d: [String: Any] = ["class": String(describing: type(of: m.view))]
        if let r = role(of: m.view) { d["role"] = r }
        if let id = m.id { d["id"] = id }
        if let text = m.text { d["text"] = text }
        // The element's frame when the match came from a published element —
        // reporting the island's would name a 440x894 rectangle for a 44pt
        // control and send every spatial consumer to the middle of the screen.
        let f = m.effectiveFrame
        d["frame"] = ["x": Double(f.minX), "y": Double(f.minY), "w": Double(f.width), "h": Double(f.height)]
        if m.elementFrame != nil { d["matchedVia"] = "accessibilityElement" }
        return d
    }
}

// MARK: - Actuation core (shared by the live tools AND macro replay, phase 1)

/// The single implementation of "how do we actually press/type/scroll a
/// resolved view" — extracted out of the three live tools so macro replay
/// (`docs/plans/automation-macros/`) calls the exact same code path instead of
/// a second copy that could drift. Nothing here changes behavior; it's a pure
/// extract-method refactor of what `TapElementTool`/`TypeTextTool`/
/// `ScrollElementTool` already did inline.
@MainActor
enum ScreenActuationEngine {
    struct TapOutcome {
        let success: Bool
        let via: String?
        let error: String?
        /// Identity of the accessibility element actually activated, when the
        /// tap went through one. An anonymous SwiftUI leaf (`_UIInheritedView`,
        /// no id, no UILabel text) is unnameable from the view tree, and the
        /// macro recorder was writing `class=_UIInheritedView` selectors that
        /// nothing could resolve on replay. This is the name it should record.
        var activatedIdentifier: String? = nil
        var activatedLabel: String? = nil
        /// One token per ladder path in order — what each tried and what it
        /// did (e.g. "control:no a11y:no gesture:containerSkipped row:HomeCell[0:0]").
        /// Turns "it didn't click through" from a shrug into a diagnosis:
        /// the path that claimed success is named, and every skip is visible.
        let trace: String
    }

    struct ScrollOutcome {
        let offset: CGPoint
        let contentSize: CGSize
    }

    // MARK: Resolve → actuate (two stages, one currency)
    //
    // Coordinates get exactly two legal homes: inside `resolveTap`, and inside
    // an explicit element-relative `MacroAnchor` that is converted back to a
    // point against the element's LIVE frame immediately before resolve runs.
    // `actuate` never sees a coordinate — it consumes the candidate list the
    // resolve stage discovered, in the same rung order the old single-pass
    // ladder tried, so behaviour is preserved while the point stops leaking
    // past resolution. The explorer's readout and the fire consume the SAME
    // `ResolvedTarget`, so the prediction cannot drift from the behaviour.

    /// One way the tap could land, discovered at resolve time.
    struct TapCandidate {
        enum Kind {
            /// A platform control (or tap-recognizer view found by the band /
            /// hit-test rungs) — wiring re-checked at fire via `actuateControl`.
            case control(UIView)
            /// A text input — tapping it MEANS focusing it.
            case focus(UIView)
            /// An accessibility element. Activation IS the probe: there is no
            /// public "could activate" check, so firing is try-and-see.
            case a11y(NSObject)
            /// The legacy `accessibilityActivate()` climb, starting here.
            case chainActivate(UIView)
            /// A view carrying its own enabled tap recognizers.
            case gesture(UIView)
            /// Container row selection, walking up from here.
            case rowSelect(UIView)
        }
        let kind: Kind
        /// The `via` string reported if this candidate fires — the historical
        /// ladder's vocabulary, kept so traces stay comparable across releases.
        let via: String
        /// Trace token stem naming how this candidate was discovered.
        let token: String
        /// Whether the readout may PROMISE this will press: true only where
        /// firing is checkable without side effects (a wired control, a
        /// focusable input, a live recognizer, a selectable row). `a11y` and
        /// `chainActivate` are never promised — `accessibilityActivate()`
        /// performs the action rather than reporting whether it could.
        let promised: Bool
        /// Whether the POINT chose this candidate (point / band / hit-test
        /// rungs). Drives `pointMattered`, which drives anchor recording.
        let pointDerived: Bool
    }

    /// Everything `actuate` needs, and the single value every consumer of a
    /// resolution reads — readout, teal outline, fire, macro record. Nothing
    /// in this struct is a screen position: coordinates stop at resolve.
    struct ResolvedTarget {
        let target: UIView
        let matchId: String?
        let matchText: String?
        let candidates: [TapCandidate]
        /// True when the tap position genuinely disambiguated — the first
        /// meaningful candidate was chosen by the point AND more than one
        /// point-eligible object was in reach. This is the "custom control
        /// that needs the exact tap point" exception: only such a tap records
        /// a `MacroAnchor`; everything else replays purely by identity.
        let pointMattered: Bool
        let resolveTrace: [String]

        /// The first candidate whose firing can be promised without a side
        /// effect — what the explorer outlines in teal and names in the
        /// readout, and the first thing `actuate` will genuinely try to drive.
        var promise: TapCandidate? { candidates.first(where: { $0.promised }) }

        /// The view a promised candidate would drive, when it is view-backed —
        /// feeds the explorer's teal outline and the record chooser.
        var promisedView: UIView? {
            switch promise?.kind {
            case .control(let v), .focus(let v), .gesture(let v), .rowSelect(let v): return v
            default: return nil
            }
        }
    }

    /// Whether anything is genuinely listening to this view. For a control,
    /// `allControlEvents` — the only wiring test that sees a block-based
    /// `addAction` handler, and empty for SwiftUI's `HostingUIButton`, which
    /// handles presses internally and silently swallows `sendActions`. For a
    /// plain view, an enabled tap recognizer. Mirrors `actuateControl` exactly
    /// — one wiring policy, both stages.
    static func controlIsWired(_ v: UIView) -> Bool {
        guard let control = v as? UIControl else {
            return v.gestureRecognizers?.contains { $0.isEnabled && $0 is UITapGestureRecognizer } == true
        }
        if control is UISwitch { return control.allControlEvents.contains(.valueChanged) }
        return [UIControl.Event.touchUpInside, .primaryActionTriggered, .valueChanged]
            .contains { control.allControlEvents.contains($0) }
    }

    /// RESOLVE: what could this tap drive? Side-effect free — nothing here
    /// fires, focuses or selects. `windowPoint` (where the user actually
    /// pointed, in the view's window coordinates) is only consulted here;
    /// with none, the view's own centre stands in for the accessibility point
    /// rungs, and the view-band / hit-test rungs stay off exactly as the old
    /// ladder kept them for predicate-addressed taps.
    ///
    /// Candidates are appended in the historical rung order (1, 2, 2a, 2b,
    /// 2c, 2c-band, 2c-bis, 2d, 3, 3-bis, 3-ter, 4, 5 — see the file header
    /// and docs/element-resolution-and-actuation.md), deduped by object so an
    /// element that declined once is never re-probed by a later rung.
    static func resolveTap(on view: UIView, matchId: String?, matchText: String?,
                           at windowPoint: CGPoint? = nil) -> ResolvedTarget {
        // Stamp the SDK version FIRST — a trace has to say what produced it.
        var trace: [String] = ["sdk=\(ripulSDKVersion)"]
        // A detached target means every coordinate derived FROM it is
        // meaningless. (A UIWindow's own `window` is nil — not detached.)
        if view.window == nil, !(view is UIWindow) { trace.append("detached") }

        var candidates: [TapCandidate] = []
        var seenA11y = Set<ObjectIdentifier>()
        var seenControls = Set<ObjectIdentifier>()
        var seenFocus = Set<ObjectIdentifier>()
        var pointDerivedObjects = Set<ObjectIdentifier>()

        func addA11y(_ el: NSObject, via: String, token: String, pointDerived: Bool) {
            guard seenA11y.insert(ObjectIdentifier(el)).inserted else { return }
            if pointDerived { pointDerivedObjects.insert(ObjectIdentifier(el)) }
            candidates.append(TapCandidate(kind: .a11y(el), via: via, token: token,
                                           promised: false, pointDerived: pointDerived))
        }
        func addControl(_ v: UIView, via: String, token: String, pointDerived: Bool) {
            guard seenControls.insert(ObjectIdentifier(v)).inserted else { return }
            if pointDerived { pointDerivedObjects.insert(ObjectIdentifier(v)) }
            candidates.append(TapCandidate(kind: .control(v), via: via, token: token,
                                           promised: controlIsWired(v), pointDerived: pointDerived))
        }
        func addFocus(_ v: UIView, token: String, pointDerived: Bool) {
            guard seenFocus.insert(ObjectIdentifier(v)).inserted else { return }
            if pointDerived { pointDerivedObjects.insert(ObjectIdentifier(v)) }
            candidates.append(TapCandidate(kind: .focus(v), via: "focus", token: token,
                                           promised: true, pointDerived: pointDerived))
        }

        // 1. The target IS a platform control. Wiring (`controlIsWired`) is
        //    what decides whether this is promised; an unwired control still
        //    stays a candidate so the trace can say `unwired` at fire time.
        //    NOT for a text input, even though UITextField is a UIControl:
        //    `actuateControl` fires `primaryActionTriggered` where wired,
        //    which on a field with a return-key handler means "submit" — but
        //    tapping a field MEANS focusing it (rung 2a), never submitting.
        if let control = view as? UIControl, !(view is UITextInput) {
            addControl(control, via: "uicontrol", token: "control", pointDerived: false)
            if !controlIsWired(control) { trace.append("control:noTargets(\(type(of: control)))") }
        } else {
            trace.append("control:no")
        }

        // 2. An accessibility element in the target's own subtree matching the
        //    requested identity (or the lone element the subtree exposes).
        if let el = TapElementTool.findAccessibilityElement(in: view, id: matchId, text: matchText) {
            addA11y(el, via: "accessibilityElement", token: "a11y", pointDerived: false)
        } else {
            trace.append("a11y:no")
        }

        // 2a. The target IS a text input — tapping it means focusing it,
        //     settled before any path that climbs to an ancestor. Identity
        //     inherited from an enclosing island points AT the island; a text
        //     input needs no identity at all.
        if let field = view as? UIView & UITextInput, field.canBecomeFirstResponder {
            addFocus(view, token: "focusSelf(\(type(of: view)))", pointDerived: false)
        }

        // 2b. Ancestor climb, STRICT identity match, space-vetoed: an
        //     ancestor's element may only stand in for the target if it
        //     occupies roughly the same space. Space cannot be inherited.
        let hasIdentity = (matchId?.isEmpty == false) || (matchText?.isEmpty == false)
        if hasIdentity {
            let targetArea = max(1, view.bounds.width * view.bounds.height)
            func representsTarget(_ el: NSObject) -> Bool {
                let f = el.accessibilityFrame
                guard f.width > 0, f.height > 0 else { return true }  // no frame to judge by
                return (f.width * f.height) <= targetArea * 3
            }
            var a: UIView? = view.superview
            while let cur = a, !(cur is UIScrollView), !(cur is UIWindow) {
                if let el = TapElementTool.findAccessibilityElement(in: cur, id: matchId, text: matchText,
                                                                    strict: true, accept: representsTarget) {
                    addA11y(el, via: "accessibilityElement(ancestor)",
                            token: "a11yAncestor(\(type(of: cur)))", pointDerived: false)
                    break
                }
                a = cur.superview
            }
        } else {
            trace.append("a11yAncestor:noIdentity")
        }

        // 2c. Point-targeted accessibility elements, tightest first — for
        //     anonymous SwiftUI leaves the point is the only signal. The
        //     screen point is the reticule when one was given, else the
        //     view's own centre (what "tap this element" means for a caller
        //     that resolved it by predicate).
        let screenPoint = Self.screenPoint(for: view, windowPoint: windowPoint)
        let hostRoot: UIView = Self.hostingAncestor(of: view) ?? view
        // Point rungs search the whole island, so an element can share the
        // point without being part of the target: the Voice settings row
        // behind the glass tab bar was pressed for a tap on the bar. An element
        // published by a view unrelated to the target (neither inside it nor
        // containing it) is someone else's, and is left out.
        Self.elementOwners = [:]
        var foreign = 0
        func belongsToTarget(_ el: NSObject) -> Bool {
            guard let owner = Self.owner(of: el) else { return true }
            let related = owner === view || owner.isDescendant(of: view) || view.isDescendant(of: owner)
            if !related { foreign += 1 }
            return related
        }
        // With no point given, "the point" is the target's centre. For a
        // container holding several controls that centre is arbitrary (the tab
        // bar's centre is whichever tab sits there), so the point rungs would
        // be a guess: skip them, and let the ladder end in the touch
        // fallback's refusal, which names the controls.
        let guessingContainer: Bool = {
            guard windowPoint == nil, let window = view.window else { return false }
            let frame = view.convert(view.bounds, to: window).intersection(window.bounds)
            guard !frame.isNull else { return false }
            return TapElementTool.interactiveParts(of: view, within: frame, in: window).count >= 2
        }()
        if guessingContainer { trace.append("point:skipped(container)") }
        let targetElements = guessingContainer ? []
            : Self.accessibilityElementsWithFrames(in: hostRoot).filter { belongsToTarget($0.el) }
        let byPoint = targetElements
            .filter { $0.frame.contains(screenPoint) }
            .sorted { $0.area < $1.area }
            .map(\.el)
        if foreign > 0 { trace.append("a11yPoint:foreign(\(foreign))") }
        for el in byPoint.prefix(4) {
            let name = el.accessibilityLabel ?? String(describing: type(of: el))
            addA11y(el, via: "accessibilityElement(point)", token: "a11yPoint(\(name))", pointDerived: true)
        }
        if byPoint.isEmpty {
            // Report the numbers — "noElement" alone cannot distinguish "the
            // point is wrong" from "the frames are wrong" from "nothing here".
            let viewScreen = UIAccessibility.convertToScreenCoordinates(view.bounds, in: view)
            let sortedAll = targetElements.sorted { $0.area < $1.area }
            let seen = sortedAll.prefix(4).map { item -> String in
                let name = item.el.accessibilityLabel ?? String(describing: type(of: item.el))
                return "\(name)@\(Self.short(item.frame))"
            }.joined(separator: "|")
            trace.append("a11yPoint:none(pt=\(Self.short(CGRect(origin: screenPoint, size: .zero)))"
                + " target=\(type(of: view))@\(Self.short(viewScreen)) host=\(type(of: hostRoot))"
                + " seen=\(targetElements.count){\(seen)})")
        }

        // 2c-band. Accessibility elements BESIDE the point: contain it
        //     vertically (the row pointed at), nearest horizontally. The
        //     dedupe in `addA11y` keeps anything from 2c from being re-probed.
        let maxBandDx = max(hostRoot.bounds.width, 320) * 0.75
        let band = targetElements
            .filter { item in
                let f = item.frame
                guard f.width > 0, f.height > 0 else { return false }
                guard f.minY - 4 <= screenPoint.y, screenPoint.y <= f.maxY + 4 else { return false }
                return abs(f.midX - screenPoint.x) <= maxBandDx
            }
            .sorted {
                let d0 = abs($0.frame.midX - screenPoint.x)
                let d1 = abs($1.frame.midX - screenPoint.x)
                return d0 != d1 ? d0 < d1 : $0.area < $1.area
            }
        for item in band.prefix(3) {
            let name = item.el.accessibilityLabel ?? String(describing: type(of: item.el))
            let dx = Int(abs(item.frame.midX - screenPoint.x))
            addA11y(item.el, via: "accessibilityElement(row)", token: "a11yBand(\(name) dx=\(dx))", pointDerived: true)
        }

        // 2c-bis. The tightest focusable text input under the point — a text
        //     view is not a control and activates nothing, but tapping one
        //     MEANS focusing it.
        //     Not a field vastly larger than what was aimed at: a 34x19 Done button
        //     "resolved" to focusing a field that merely contained its point.
        if let field = Self.textInput(in: hostRoot, containing: screenPoint) {
            let fieldArea = field.bounds.width * field.bounds.height
            let targetArea = max(view.bounds.width * view.bounds.height, 1)
            if fieldArea <= targetArea * 8 || view is UITextInput {
                addFocus(field, token: "focusAtPoint(\(type(of: field)))", pointDerived: true)
            } else {
                trace.append("focusAtPoint:skipped(\(type(of: field)) \(Int(fieldArea))pt² vs target \(Int(targetArea))pt²)")
            }
        }

        // 2d. The lone element the enclosing island publishes — still level
        //     with where the user pointed. LOCALITY IS REQUIRED: a rule with
        //     no reference to the point pressed one button from anywhere on a
        //     single-island screen. Being last makes a rung late, not safe.
        let islandY = windowPoint.map { Self.screenPoint(for: view, windowPoint: $0).y }
        if hostRoot !== view,
           let el = TapElementTool.findAccessibilityElement(
               in: hostRoot, id: matchId, text: matchText,
               accept: { candidate in
                   guard let islandY else { return true }
                   let f = candidate.accessibilityFrame
                   guard f.height > 0 else { return true }
                   return f.minY - 8 <= islandY && islandY <= f.maxY + 8
               }) {
            addA11y(el, via: "accessibilityElement(island)",
                    token: "a11yIsland(\(el.accessibilityLabel ?? "unnamed"))", pointDerived: true)
        }

        // 3. The `accessibilityActivate()` climb — a blind probe, never
        //    promised, coordinate-free, so the climb itself runs at fire time.
        candidates.append(TapCandidate(kind: .chainActivate(view), via: "accessibilityActivate",
                                       token: "chain", promised: false, pointDerived: false))

        // 3-bis / 3-ter. The VIEW band and the platform's own hit-test — only
        // when the caller really pointed somewhere (the old ladder's gate).
        if let windowPoint {
            var bandControls: [(UIView, CGFloat)] = []
            var stack: [UIView] = [hostRoot]
            while let cur = stack.popLast() {
                guard !cur.isHidden, cur.alpha > 0.01 else { continue }
                stack.append(contentsOf: cur.subviews)
                guard cur.isUserInteractionEnabled else { continue }
                guard Self.isBandActuatable(cur) else { continue }
                let f = cur.convert(cur.bounds, to: nil)
                guard f.width > 0, f.height > 0 else { continue }
                guard f.minY - 4 <= windowPoint.y, windowPoint.y <= f.maxY + 4 else { continue }
                // Gap to the NEAREST EDGE — zero for anything the point is
                // level with, growing only as you leave it.
                let gap = max(0, max(f.minX - windowPoint.x, windowPoint.x - f.maxX))
                bandControls.append((cur, gap))
            }
            bandControls.sort { $0.1 < $1.1 }
            // AMBIGUITY is the danger, not distance: when the point is level
            // with exactly one control, that control is what was meant however
            // wide the row is; level with several, refuse and name them.
            let nearest = bandControls.first?.1 ?? 0
            let contested = bandControls.dropFirst().contains { $0.1 < nearest + 44 }
            if contested, nearest > 8 {
                let names = bandControls.prefix(3)
                    .map { "\(type(of: $0.0))@\(Int($0.1))" }.joined(separator: "|")
                trace.append("viewBand:ambiguous(\(bandControls.count)){\(names)}")
                bandControls = []
            }
            for (candidate, dx) in bandControls.prefix(3) {
                addControl(candidate, via: "control(row)",
                           token: "viewBand(\(type(of: candidate)) dx=\(Int(dx)))", pointDerived: true)
            }
            // Ask the PLATFORM what is under the point when our own search
            // found nothing — hitTest is the resolution a real finger
            // triggers. `windowPoint` is already in the host window's space.
            if bandControls.isEmpty, let hostWindow = view.window ?? ScreenElementFinder.hostWindow() {
                var hit = hostWindow.hitTest(windowPoint, with: nil)
                var hops = 0
                var added = 0
                while let cur = hit, hops < 5 {
                    if Self.isBandActuatable(cur) {
                        addControl(cur, via: "control(hitTest)",
                                   token: "hitTest(\(type(of: cur)))", pointDerived: true)
                        added += 1
                    }
                    hit = cur.superview
                    hops += 1
                }
                if added == 0 { trace.append("hitTest:no viewBand:none") }
            }
        }

        // 4. Tap gesture recognizers up the chain, stopping at container
        //    boundaries (a table's recognizers are selection machinery with a
        //    STALE location; above it live global gestures like
        //    keyboard-dismiss that claim hollow successes). The boundary must
        //    not fire on the element itself: a UITextView IS a UIScrollView,
        //    and its caret-placing recognizer is real.
        var g: UIView? = view
        var gestureStoppedAtBoundary = false
        var isTargetItself = true
        var foundGesture = false
        while let cur = g {
            let scrollBoundaryApplies = !isTargetItself
            isTargetItself = false
            if (scrollBoundaryApplies && cur is UIScrollView) || cur is UIWindow {
                gestureStoppedAtBoundary = true
                break
            }
            if cur.gestureRecognizers?.contains(where: { $0.isEnabled && $0 is UITapGestureRecognizer }) == true {
                candidates.append(TapCandidate(kind: .gesture(cur), via: "tapGesture",
                                               token: "gesture(\(type(of: cur)))",
                                               promised: !foundGesture, pointDerived: false))
                foundGesture = true
            }
            g = cur.superview
        }
        if !foundGesture {
            trace.append(gestureStoppedAtBoundary ? "gesture:stoppedAtBoundary" : "gesture:no")
        }

        // 5. Container row selection — the broadest fallback, so it stays
        //    last. Dry-run here (find the cell, the owner, the delegate);
        //    the selection itself happens at fire time.
        if let detail = Self.selectContainerRow(of: view, dryRun: true) {
            candidates.append(TapCandidate(kind: .rowSelect(view), via: "rowSelection",
                                           token: "row(\(detail))", promised: true, pointDerived: false))
        }

        // The point "mattered" when it, and not identity, chose the outcome:
        // the first meaningful candidate is point-derived AND more than one
        // point-eligible object was in reach (with one, any point inside the
        // element would have found the same answer). `chainActivate` is a
        // blind probe and doesn't count as meaningful.
        let firstMeaningful = candidates.first { $0.promised || $0.pointDerived }
        let pointMattered = (firstMeaningful?.pointDerived == true) && pointDerivedObjects.count >= 2

        trace.append("resolve:\(candidates.count)cand["
            + candidates.prefix(8).map(\.token).joined(separator: ",")
            + (candidates.count > 8 ? ",…" : "") + "]"
            + (pointMattered ? " pointMattered" : ""))

        return ResolvedTarget(target: view, matchId: matchId, matchText: matchText,
                              candidates: candidates, pointMattered: pointMattered,
                              resolveTrace: trace)
    }

    /// ACTUATE: make the resolved thing do its thing. Walks the candidates in
    /// resolve order and returns the first that genuinely works — with the
    /// same wiring honesty the old ladder learned (`sendActions` on an
    /// unwired control is a silent no-op; reporting it as success is worse
    /// than failing). No coordinates: every candidate was already chosen, by
    /// identity or by locality, at resolve time.
    static func actuate(_ resolved: ResolvedTarget) -> TapOutcome {
        var trace = resolved.resolveTrace

        func success(via: String, token: String, id: String?, label: String?) -> TapOutcome {
            ScreenSnapshotStore.shared.invalidate()
            trace.append(token)
            return TapOutcome(success: true, via: via, error: nil,
                              activatedIdentifier: id, activatedLabel: label,
                              trace: trace.joined(separator: " "))
        }

        for c in resolved.candidates {
            switch c.kind {
            case .control(let v):
                if Self.actuateControl(v) {
                    return success(via: c.via, token: "\(c.token):fired",
                                   id: ScreenElementFinder.identifier(of: v),
                                   label: v.accessibilityLabel ?? InspectedView.textContent(of: v))
                }
                trace.append("\(c.token):unwired")

            case .focus(let v):
                if v.canBecomeFirstResponder, v.becomeFirstResponder() {
                    return success(via: c.via, token: "\(c.token):activated",
                                   id: v.accessibilityIdentifier, label: v.accessibilityLabel)
                }
                trace.append("\(c.token):declined")

            case .a11y(let el):
                if el.accessibilityActivate() {
                    return success(via: c.via, token: "\(c.token):activated",
                                   id: InspectedView.objectAccessibilityIdentifier(el),
                                   label: el.accessibilityLabel)
                }
                trace.append("\(c.token):declined")

            case .chainActivate(let from):
                var v: UIView? = from
                var activated: UIView?
                while let cur = v {
                    if cur.responds(to: #selector(UIResponder.accessibilityActivate)), cur.accessibilityActivate() {
                        activated = cur
                        break
                    }
                    v = cur.superview
                }
                if let cur = activated {
                    return success(via: c.via, token: "chain:activated(\(type(of: cur)))", id: nil, label: nil)
                }
                trace.append("chain:no")

            case .gesture(let v):
                var fired = false
                for gr in v.gestureRecognizers ?? [] where gr.isEnabled {
                    guard let tap = gr as? UITapGestureRecognizer else { continue }
                    if TapElementTool.fireTapTargets(of: tap) { fired = true; break }
                }
                if fired {
                    return success(via: c.via, token: "gesture:fired(\(type(of: v)))", id: nil, label: nil)
                }
                trace.append("gesture:noFire(\(type(of: v)))")

            case .rowSelect(let v):
                if let detail = Self.selectContainerRow(of: v) {
                    ScreenSnapshotStore.shared.invalidate()
                    trace.append("row:\(detail)")
                    return TapOutcome(success: true, via: detail, error: nil,
                                      trace: trace.joined(separator: " "))
                }
                trace.append("row:noCell")
            }
        }

        // The trace IS the diagnosis — carry it in the message so one report
        // is enough.
        let joined = trace.joined(separator: " ")
        return TapOutcome(success: false, via: nil,
                          error: "Element found but not tappable by any path (not a control, no activatable accessibility element, no tap gesture, not inside a selectable cell). Trace: \(joined)",
                          trace: joined)
    }

    /// The tap, as one call — resolve then actuate. `windowPoint` is where the
    /// user actually pointed, in the view's window coordinates; it is consumed
    /// entirely inside `resolveTap` and never crosses into actuation.
    static func performTap(on view: UIView, matchId: String?, matchText: String?,
                           at windowPoint: CGPoint? = nil) -> TapOutcome {
        let endedEditing = endEditingElsewhere(than: view)
        let outcome = actuate(resolveTap(on: view, matchId: matchId, matchText: matchText, at: windowPoint))
        guard endedEditing else { return outcome }
        var marked = TapOutcome(success: outcome.success, via: outcome.via, error: outcome.error,
                                trace: "endedEditing " + outcome.trace)
        marked.activatedIdentifier = outcome.activatedIdentifier
        marked.activatedLabel = outcome.activatedLabel
        return marked
    }

    /// While a text field is being edited, a SwiftUI sheet published NO accessibility
    /// elements at the point of its own Done button (`seen=0`), so the ladder fell
    /// through to focusing a text field and reported that as the tap. A person tapping
    /// a button elsewhere takes focus out of the field, so do that first — unless the
    /// target IS the field being edited (or contains it, or sits inside it).
    private static func endEditingElsewhere(than target: UIView) -> Bool {
        guard let window = target.window ?? ScreenElementFinder.hostWindow(),
              let editing = firstResponderInput(in: window) else { return false }
        if editing === target || editing.isDescendant(of: target) || target.isDescendant(of: editing) { return false }
        window.endEditing(true)
        window.layoutIfNeeded()
        return true
    }

    private static func firstResponderInput(in root: UIView) -> UIView? {
        if root.isFirstResponder, root is UITextInput { return root }
        for sub in root.subviews {
            if let hit = firstResponderInput(in: sub) { return hit }
        }
        return nil
    }

    /// Where the tap lands, in SCREEN coordinates — the space accessibility
    /// frames live in. `windowPoint` is in the view's window; with none, the
    /// view's own centre stands in.
    /// Eligible for the view band: a control the platform can actuate, or a view
    /// carrying its own tap recognizer. Scroll views are excluded for the same
    /// reason the gesture climb stops at them — their recognizers are scroll and
    /// selection machinery, not this element's semantics.
    static func isBandActuatable(_ v: UIView) -> Bool {
        if v is UIScrollView { return false }
        if v is UIControl { return true }
        return v.gestureRecognizers?.contains { $0.isEnabled && $0 is UITapGestureRecognizer } == true
    }

    /// Actuate a control the way the PLATFORM does, and report honestly whether
    /// anything was wired to receive it. `sendActions` on a control with no
    /// targets is a silent no-op — reporting that as success is the bug this
    /// ladder already learned once with SwiftUI's HostingUIButton.
    static func actuateControl(_ v: UIView) -> Bool {
        // `allControlEvents` is the right wiring test, and the only one that
        // sees a BLOCK handler. The first cut asked
        // `actions(forTarget:forControlEvent:)`, which reports target/action
        // pairs only — so a control wired with `addAction(UIAction { … })`, the
        // modern idiom and most current UIKit code, looked unwired and was
        // refused. A guard against false success turned into a false refusal.
        // This still excludes SwiftUI's HostingUIButton, which registers no
        // control events at all because it handles the press internally, so the
        // protection that guard existed for is intact.
        if let sw = v as? UISwitch {
            guard sw.allControlEvents.contains(.valueChanged) else { return false }
            sw.setOn(!sw.isOn, animated: true)
            sw.sendActions(for: .valueChanged)
            return true
        }
        if let control = v as? UIControl {
            for event in [UIControl.Event.touchUpInside, .primaryActionTriggered, .valueChanged]
            where control.allControlEvents.contains(event) {
                control.sendActions(for: event)
                return true
            }
            return false
        }
        for gr in v.gestureRecognizers ?? [] where gr.isEnabled {
            guard let tap = gr as? UITapGestureRecognizer else { continue }
            if TapElementTool.fireTapTargets(of: tap) { return true }
        }
        return false
    }

    private static func screenPoint(for view: UIView, windowPoint: CGPoint?) -> CGPoint {
        // A window point converts through a WINDOW, never through the target
        // view. The view can be DETACHED by the time it is actuated — macro
        // recording captures the element on a double-tap and acts on it after
        // the action chooser, and SwiftUI recycles its scaffolding views on any
        // re-render in between. Both `convert(_:from: nil)` and
        // `convertToScreenCoordinates(_:in:)` silently no-op on a window-less
        // view, so the result stayed in the view's LOCAL space and was compared
        // against SCREEN-space accessibility frames: nothing ever matched, and
        // the failure looked like "there is nothing under the point".
        if let wp = windowPoint, let anchor = view.window ?? ScreenElementFinder.hostWindow() {
            return UIAccessibility.convertToScreenCoordinates(CGRect(origin: wp, size: .zero), in: anchor).origin
        }
        // No point given: the view's own centre, which needs the view itself.
        let centre = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        return UIAccessibility.convertToScreenCoordinates(CGRect(origin: centre, size: .zero), in: view).origin
    }

    /// The SwiftUI hosting view enclosing `view` — the boundary of one SwiftUI
    /// island. Everything under it is SwiftUI's own scaffolding, and the
    /// accessibility elements for the whole island hang off the hosting view,
    /// not off the leaves. Matched by class name because the type is private to
    /// SwiftUI. Bounded so a deep UIKit hierarchy can't walk to the window.
    private static func hostingAncestor(of view: UIView) -> UIView? {
        var cur: UIView? = view
        var hops = 0
        while let v = cur, hops < 12 {
            if String(describing: type(of: v)).contains("HostingView") { return v }
            cur = v.superview
            hops += 1
        }
        return nil
    }

    /// The tightest focusable text input under `screenPoint` within `root`.
    /// Views, not accessibility elements: a text view IS the thing that takes
    /// focus, and SwiftUI's `TextField`/`TextEditor` are backed by exactly
    /// these UIKit types.
    private static func textInput(in root: UIView, containing screenPoint: CGPoint) -> UIView? {
        var best: UIView?
        var bestArea = CGFloat.greatestFiniteMagnitude
        func walk(_ v: UIView, depth: Int) {
            if depth > 60 { return }
            for sub in v.subviews where !sub.isHidden && sub.alpha > 0.01 {
                if sub is UITextInput, sub.canBecomeFirstResponder {
                    let f = UIAccessibility.convertToScreenCoordinates(sub.bounds, in: sub)
                    if f.contains(screenPoint) {
                        let area = f.width * f.height
                        if area < bestArea { bestArea = area; best = sub }
                    }
                }
                walk(sub, depth: depth + 1)
            }
        }
        if root is UITextInput, root.canBecomeFirstResponder,
           UIAccessibility.convertToScreenCoordinates(root.bounds, in: root).contains(screenPoint) {
            best = root
            bestArea = root.bounds.width * root.bounds.height
        }
        walk(root, depth: 0)
        return best
    }

    /// Compact "x,y,w,h" for traces — full precision is noise in a one-line
    /// diagnostic that has to survive being pasted out of a UI.
    private static func short(_ r: CGRect) -> String {
        // `Int(_:)` traps on an infinite or NaN value, and `CGRect.null` has an infinite
        // origin: tapping the chat's composer killed the app here (15 Pro Max, 16 November 2026).
        func n(_ v: CGFloat) -> String { v.isFinite ? "\(Int(v))" : "-" }
        return r.size == .zero ? "\(n(r.origin.x)),\(n(r.origin.y))"
                               : "\(n(r.origin.x)),\(n(r.origin.y)),\(n(r.width)),\(n(r.height))"
    }

    /// Every accessibility element under `root` paired with its screen frame
    /// and area, walked once so callers (Rung 2c point match, miss diagnostic,
    /// and Rung 2c-band) filter and sort cached rectangles instead of walking
    /// the accessibility + subview tree twice and re-querying
    /// `accessibilityFrame` hundreds of times per drag step.
    ///
    /// `elementOwners` records the UIView each element came from: the element
    /// itself when it is a view, else the view that published it. Lets a point
    /// rung tell an element of the target from one that merely shares its point
    /// (a row behind a glass bar).
    private struct PositionedAccessibilityElement {
        let el: NSObject
        let frame: CGRect
        let area: CGFloat
    }

    private static var elementOwners: [ObjectIdentifier: UIView] = [:]

    private static func owner(of element: NSObject) -> UIView? {
        elementOwners[ObjectIdentifier(element)]
    }

    private static func accessibilityElementsWithFrames(in root: NSObject) -> [PositionedAccessibilityElement] {
        var items: [PositionedAccessibilityElement] = []
        var seen = Set<ObjectIdentifier>()
        var visited = 0
        var owners: [ObjectIdentifier: UIView] = [:]
        var currentOwner: UIView? = root as? UIView
        func visit(_ obj: NSObject, depth: Int) {
            if depth > 60 || visited > 400 { return }
            guard seen.insert(ObjectIdentifier(obj)).inserted else { return }
            visited += 1
            let outerOwner = currentOwner
            if let v = obj as? UIView { currentOwner = v }
            defer { currentOwner = outerOwner }

            if obj.isAccessibilityElement {
                let f = obj.accessibilityFrame
                items.append(PositionedAccessibilityElement(el: obj, frame: f, area: f.width * f.height))
                if let o = currentOwner { owners[ObjectIdentifier(obj)] = o }
            }

            var children: [NSObject] = []
            if let els = obj.accessibilityElements as? [NSObject] {
                children = els
            } else {
                let n = obj.accessibilityElementCount()
                if n > 0 && n != NSNotFound {
                    for i in 0..<n { if let e = obj.accessibilityElement(at: i) as? NSObject { children.append(e) } }
                }
            }
            for c in children { visit(c, depth: depth + 1) }

            // Subviews TOO, not "only if no published elements". A container's
            // `accessibilityElements` array is VoiceOver's reading order, not an
            // inventory of what is interactive — a hosting view that publishes
            // [Add attachment, Notes] can still contain a text editor, and
            // returning early on the published array made everything else
            // invisible to the point search. That reported `seen=2` and read as
            // "the app exposes nothing here" when the walk simply never looked.
            // Deduped by identity, since a published element is usually a view
            // in the subtree as well.
            if let v = obj as? UIView {
                for sub in v.subviews where !sub.isHidden && sub.alpha > 0.01 { visit(sub, depth: depth + 1) }
            }
        }
        visit(root, depth: 0)
        elementOwners.merge(owners) { _, new in new }
        return items
    }

    /// Walk up to the nearest table/collection cell, then to its owning
    /// container, and perform the selection the delegate would get from a
    /// real tap — `selectRow`/`selectItem` for visual fidelity, then the
    /// `didSelect` call itself (the semantic). Respects `allowsSelection`
    /// and `responds(to:)` so a non-selectable list is correctly not a tap.
    /// Returns a via string naming WHAT was selected (cell class +
    /// section:row), so a wrong-target selection is immediately visible.
    /// `dryRun` answers "would this select, and what?" without selecting —
    /// the resolve stage's discovery mode. One implementation, two modes, so
    /// the promise and the act can never encode different policies.
    private static func selectContainerRow(of view: UIView, dryRun: Bool = false) -> String? {
        var cell: UIView?
        var v: UIView? = view
        while let cur = v {
            if cur is UITableViewCell || cur is UICollectionViewCell { cell = cur; break }
            v = cur.superview
        }
        guard let cell else { return nil }

        var owner = cell.superview
        while let cur = owner {
            if let table = cur as? UITableView,
               let tableCell = cell as? UITableViewCell,
               table.allowsSelection,
               let indexPath = table.indexPath(for: tableCell),
               let delegate = table.delegate,
               delegate.responds(to: #selector(UITableViewDelegate.tableView(_:didSelectRowAt:))) {
                if !dryRun {
                    table.selectRow(at: indexPath, animated: true, scrollPosition: .none)
                    delegate.tableView?(table, didSelectRowAt: indexPath)
                }
                return "rowSelection \(String(describing: type(of: tableCell)))[\(indexPath.section):\(indexPath.row)]"
            }
            if let collection = cur as? UICollectionView,
               let collectionCell = cell as? UICollectionViewCell,
               collection.allowsSelection,
               let indexPath = collection.indexPath(for: collectionCell),
               let delegate = collection.delegate,
               delegate.responds(to: #selector(UICollectionViewDelegate.collectionView(_:didSelectItemAt:))) {
                if !dryRun {
                    collection.selectItem(at: indexPath, animated: true, scrollPosition: [])
                    delegate.collectionView?(collection, didSelectItemAt: indexPath)
                }
                return "itemSelection \(String(describing: type(of: collectionCell)))[\(indexPath.section):\(indexPath.item)]"
            }
            owner = cur.superview
        }
        return nil
    }

    /// Set a text field/view's content, firing the same change notification
    /// real typing would. `nil` return means no text-input view was found at
    /// or below `view`.
    /// Set the VALUE of a value-bearing control, rather than pretending to
    /// operate it.
    ///
    /// A date picker's wheels cannot be meaningfully driven through public API,
    /// and mechanically simulating a spin would be an elaborate way to produce
    /// what one property assignment produces exactly. `UIDatePicker.date` plus
    /// `.valueChanged` IS what a real spin delivers to the app — the same
    /// handler, the same value — so a macro should record the VALUE, which is
    /// also the thing worth re-reading later ("set the clock-in to 09:00"),
    /// where a gesture recording would be unreadable and brittle.
    ///
    /// Dates are simply the first instance: every UIKit control that carries a
    /// value has this shape, and none of them were reachable before.
    static func performSetValue(on view: UIView, value: String) -> TapOutcome {
        var trace: [String] = ["sdk=\(ripulSDKVersion)"]
        // At-or-below, then the enclosing SwiftUI island — the same reach the
        // tap and type paths needed, for the same reason: the target is often
        // scaffolding and the control is a sibling within the island.
        let scope: [UIView] = [view] + (Self.hostingAncestor(of: view).map { [$0] } ?? [])
        for root in scope {
            guard let control = Self.valueControl(in: root) else { continue }
            trace.append("found:\(type(of: control))")
            if let outcome = Self.apply(value, to: control, trace: &trace) { return outcome }
        }
        trace.append("setValue:noControl")
        return TapOutcome(success: false, via: nil,
                          error: "No value-bearing control at or below this element (date picker, switch, "
                               + "slider, stepper, segmented control, picker or text field). Trace: "
                               + trace.joined(separator: " "),
                          trace: trace.joined(separator: " "))
    }

    /// Whether a value-bearing control exists at, below, or in the same
    /// SwiftUI island as `view` — so the recording chooser can offer "Set
    /// value" only where it means something, rather than listing an action
    /// that will refuse.
    static func hasValueControl(at view: UIView) -> Bool {
        if valueControl(in: view) != nil { return true }
        if let island = hostingAncestor(of: view) { return valueControl(in: island) != nil }
        return false
    }

    /// The first control in `root`'s subtree that carries a value.
    private static func valueControl(in root: UIView) -> UIView? {
        if Self.isValueBearing(root) { return root }
        for sub in root.subviews where !sub.isHidden && sub.alpha > 0.01 {
            if let found = valueControl(in: sub) { return found }
        }
        return nil
    }

    private static func isValueBearing(_ v: UIView) -> Bool {
        v is UIDatePicker || v is UISwitch || v is UISlider || v is UIStepper
            || v is UISegmentedControl || v is UIPickerView || v is UITextField || v is UITextView
    }

    /// Apply `value` to a control, then fire `.valueChanged` — the notification
    /// a real interaction produces, and the thing the app's handler listens to.
    /// Setting the property alone would change the display and tell nobody.
    private static func apply(_ value: String, to control: UIView, trace: inout [String]) -> TapOutcome? {
        func done(_ via: String, _ shown: String) -> TapOutcome {
            (control as? UIControl)?.sendActions(for: .valueChanged)
            ScreenSnapshotStore.shared.invalidate()
            trace.append("setValue:\(via)")
            return TapOutcome(success: true, via: "setValue(\(via))", error: nil,
                              activatedIdentifier: control.accessibilityIdentifier,
                              activatedLabel: shown, trace: trace.joined(separator: " "))
        }

        switch control {
        case let picker as UIDatePicker:
            guard let date = Self.parseDate(value, mode: picker.datePickerMode) else {
                trace.append("setValue:unparsableDate")
                return TapOutcome(success: false, via: nil,
                                  error: "Could not read \"\(value)\" as a date/time. Accepts ISO8601 "
                                       + "(2026-08-02T09:00), \"yyyy-MM-dd HH:mm\", \"yyyy-MM-dd\" or \"HH:mm\".",
                                  trace: trace.joined(separator: " "))
            }
            picker.setDate(date, animated: true)
            return done("date", ISO8601DateFormatter().string(from: date))

        case let s as UISwitch:
            let on = ["1", "true", "on", "yes"].contains(value.lowercased())
            s.setOn(on, animated: true)
            return done("switch", on ? "on" : "off")

        case let slider as UISlider:
            guard let n = Float(value) else { return nil }
            slider.setValue(n, animated: true)
            return done("slider", value)

        case let stepper as UIStepper:
            guard let n = Double(value) else { return nil }
            stepper.value = n
            return done("stepper", value)

        case let seg as UISegmentedControl:
            if let i = Int(value), i >= 0, i < seg.numberOfSegments {
                seg.selectedSegmentIndex = i
                return done("segment", "index \(i)")
            }
            for i in 0..<seg.numberOfSegments where seg.titleForSegment(at: i)?
                .caseInsensitiveCompare(value) == .orderedSame {
                seg.selectedSegmentIndex = i
                return done("segment", seg.titleForSegment(at: i) ?? value)
            }
            trace.append("setValue:noSuchSegment")
            return nil

        case let picker as UIPickerView:
            // Row index only: titles live in the delegate and reading them back
            // is not reliably available.
            guard let row = Int(value), picker.numberOfComponents > 0,
                  row >= 0, row < picker.numberOfRows(inComponent: 0) else {
                trace.append("setValue:badRow")
                return nil
            }
            picker.selectRow(row, inComponent: 0, animated: true)
            picker.delegate?.pickerView?(picker, didSelectRow: row, inComponent: 0)
            ScreenSnapshotStore.shared.invalidate()
            trace.append("setValue:pickerRow")
            return TapOutcome(success: true, via: "setValue(pickerRow)", error: nil,
                              activatedIdentifier: picker.accessibilityIdentifier,
                              activatedLabel: "row \(row)", trace: trace.joined(separator: " "))

        case is UITextField, is UITextView:
            let (ok, err) = Self.performType(on: control, text: value, append: false)
            trace.append(ok ? "setValue:text" : "setValue:textFailed")
            return TapOutcome(success: ok, via: ok ? "setValue(text)" : nil, error: err,
                              activatedIdentifier: control.accessibilityIdentifier,
                              activatedLabel: value, trace: trace.joined(separator: " "))

        default:
            return nil
        }
    }

    /// Lenient on format, because a macro author writes what they mean rather
    /// than what a formatter wants.
    private static func parseDate(_ raw: String, mode: UIDatePicker.Mode) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withFullDate, .withTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        if let d = iso.date(from: raw) { return d }
        let patterns = ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd", "HH:mm", "HH:mm:ss"]
        for p in patterns {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = p
            guard let parsed = f.date(from: raw) else { continue }
            // A bare time means "today at that time" — a time picker set to
            // 1970 would be technically correct and useless.
            if p.hasPrefix("HH") {
                let cal = Calendar.current
                let t = cal.dateComponents([.hour, .minute, .second], from: parsed)
                return cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0,
                                second: t.second ?? 0, of: Date())
            }
            return parsed
        }
        return nil
    }

    static func performType(on view: UIView, text: String, append: Bool) -> (success: Bool, error: String?) {
        // At-or-below first, then the enclosing SwiftUI island. A target inside
        // an island is routinely scaffolding with nothing beneath it — a stamp,
        // an `_UIInheritedView` — while the real field is a sibling branch
        // within the same hosting view. The tap ladder already reaches it that
        // way (the focus path); typing refused instead, which made "type into
        // this field" fail on a field the explorer had selected correctly.
        let input = TypeTextTool.textInput(in: view) ?? Self.islandInput(for: view)
        guard let input else {
            return (false, "Element found but no text input at or below it, and none under it in its SwiftUI island (or several, none under it). Match the field itself (role=\"field\", or its accessibility id).")
        }
        _ = input.view.becomeFirstResponder()
        let newText = append ? (input.currentText + text) : text
        input.setText(newText)
        ScreenSnapshotStore.shared.invalidate()
        return (true, nil)
    }

    /// The text field a SwiftUI element names, found in its island. The FIELD UNDER
    /// the element, not the island's first field: a `.uiKitIdentifier` stamp sits over
    /// the field it names with no input beneath it, and "the first input in the
    /// island" typed a card's body text into its title field, the sheet's first field.
    /// Falls back to the island's only field when there is exactly one; never guesses
    /// between several.
    private static func islandInput(for view: UIView) -> TypeTextTool.TextInputBox? {
        guard let island = hostingAncestor(of: view) else { return nil }
        if let hit = textInput(in: island, containing: screenPoint(for: view, windowPoint: nil)),
           let box = TypeTextTool.TextInputBox(hit) {
            return box
        }
        var inputs: [UIView] = []
        func collect(_ v: UIView, depth: Int) {
            guard depth < 60, inputs.count < 2 else { return }
            for sub in v.subviews where !sub.isHidden && sub.alpha > 0.01 {
                if TypeTextTool.TextInputBox(sub) != nil { inputs.append(sub) } else { collect(sub, depth: depth + 1) }
            }
        }
        collect(island, depth: 0)
        return inputs.count == 1 ? TypeTextTool.TextInputBox(inputs[0]) : nil
    }

    /// Scroll by a fraction of the visible size in one direction, clamped to
    /// content bounds — identical math to the shipped `scroll_element`.
    static func performScroll(on scrollView: UIScrollView, direction: String, amount: Double) -> ScrollOutcome {
        let fraction: CGFloat
        switch direction {
        case "up": fraction = -1
        case "left": fraction = -1
        default: fraction = 1
        }
        let horizontal = direction == "left" || direction == "right"
        var offset = scrollView.contentOffset
        if horizontal {
            let step = scrollView.bounds.width * amount * fraction
            offset.x = max(-scrollView.adjustedContentInset.left,
                           min(scrollView.contentSize.width - scrollView.bounds.width + scrollView.adjustedContentInset.right, offset.x + step))
        } else {
            let step = scrollView.bounds.height * amount * fraction
            offset.y = max(-scrollView.adjustedContentInset.top,
                           min(scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom, offset.y + step))
        }
        scrollView.setContentOffset(offset, animated: true)
        ScreenSnapshotStore.shared.invalidate()
        return ScrollOutcome(offset: offset, contentSize: scrollView.contentSize)
    }
}

// MARK: - tap_element

public struct TapElementTool: NativeTool {
    public let name = "tap_element"
    public let description = "Tap an on-screen element (button, row, tab) in the host app. Addressing is a "
        + "predicate query — every given predicate ANDs together, XPath-style: handle (preferred, exact) > "
        + "id/text/role/class, optionally scoped by 'within'. Example: within={text:\"Alice\"}, role=\"button\" "
        + "taps the button inside Alice's row. Ambiguous queries (several disjoint matches) FAIL with a "
        + "candidate list — refine with within/role/id, or pass nth. Nested duplicates (button + its label) "
        + "collapse to the container, except that a SwiftUI element's own stamp beats a larger container "
        + "that adopted its id. A handle stays valid after other taps while its element hasn't moved or "
        + "changed. text also presses a system alert's button (e.g. text=\"Cancel\")."
    public let inputSchema: [String: Any] = ToolSchema.object(
        .string("handle", "Handle from the last inspect_screen (e.g. \"e7\") — taps exactly that element (preferred)"),
        .selector("within", "Anchor container: search only inside its subtree, e.g. {text:\"Alice\"} for the row containing Alice"),
        .string("id", "Accessibility id / uiKitIdentifier of the element (exact)"),
        .string("text", "Visible text to match (case-insensitive substring)"),
        .stringEnum("role", "Element role (see inspect_screen's role field)", values: ScreenElementFinder.roleVocabulary),
        .string("class", "Class-name substring (e.g. \"Button\", \"BarButton\")"),
        .integer("nth", "0-based ordinal when several disjoint elements match (last resort)"),
        .bool("touch", "Press it with a real finger touch at its centre instead of its control or accessibility "
              + "action (debug builds). Used automatically when nothing else can press the element.")
    )

    /// SDK-internal — see `RipulDeveloperOnlyTool`.
    init() {}

    @MainActor
    public func execute(args: [String: Any]) async throws -> Any {
        try SecureInputProtection.checkScreen()
        if let alertResult = Self.pressAlertAction(args: args) { return alertResult }
        let target: ScreenElementFinder.Match
        let matchCount: Int
        ScreenElementFinder.lastStampDecision = nil
        switch ScreenElementFinder.resolveTarget(args: args) {
        case .failure(let error): return error
        case .target(let m, let count): target = m; matchCount = count
        }
        if args["touch"] as? Bool == true {
            return await Self.touch(target, matchCount: matchCount, ladderTrace: nil)
        }
        let outcome = ScreenActuationEngine.performTap(on: target.view,
                                                        matchId: args["id"] as? String,
                                                        matchText: args["text"] as? String)
        // `activated` + `trace` are the answer to "it tapped, but the app did
        // the wrong thing": the matched VIEW is often a whole SwiftUI island,
        // and which element inside it was pressed is the part that decides
        // what happens. Reporting only `via` made a wrong-target activation
        // indistinguishable from a correct one.
        if outcome.success {
            var result: [String: Any] = ["success": true, "via": outcome.via as Any, "matched": matchCount,
                                         "element": ScreenElementFinder.describe(target),
                                         "trace": outcome.trace]
            if let stamp = ScreenElementFinder.lastStampDecision { result["stamp"] = stamp }
            if let a = outcome.activatedLabel { result["activated"] = a }
            if let a = outcome.activatedIdentifier { result["activatedId"] = a }
            return result
        }
        if TouchSynthesizer.isAvailable {
            // Nothing semantic presses it (a UITabBar item, a custom control):
            // a finger would, so use one.
            return await Self.touch(target, matchCount: matchCount, ladderTrace: outcome.trace)
        }
        return ["success": false, "matched": matchCount, "element": ScreenElementFinder.describe(target),
                "trace": outcome.trace, "error": outcome.error as Any,
                "stamp": ScreenElementFinder.lastStampDecision as Any]
    }

    /// A real touch at the centre of the match's visible part — refused when
    /// something else would take the finger there (an overlay, a sheet).
    @MainActor
    static func touch(_ target: ScreenElementFinder.Match, matchCount: Int, ladderTrace: String?) async -> [String: Any] {
        var result: [String: Any] = ["matched": matchCount, "element": ScreenElementFinder.describe(target)]
        let prefix = ladderTrace.map { $0 + " " } ?? ""
        if let reason = TouchSynthesizer.unavailableReason {
            result["success"] = false
            result["error"] = "Real touches are unavailable: \(reason)"
            result["code"] = TouchSynthesizer.unavailableCode ?? "touch_left_out"
            return result
        }
        let window = target.window
        let visible = target.effectiveFrame.intersection(window.bounds)
        guard !visible.isNull, visible.width >= 1, visible.height >= 1 else {
            result["success"] = false
            result["error"] = "The element is off screen; scroll it into view first"
            result["trace"] = prefix + "touch:offscreen"
            return result
        }
        // A container holding several controls has no single thing a finger at
        // its centre means: the tab bar's centre is whichever tab sits there,
        // a screen's centre is whichever row does. Pressing it reported success
        // for the wrong tab, and in a read-only test a blind touch opened a
        // chat by luck. Name the controls instead of guessing.
        let parts = interactiveParts(of: target.view, within: visible, in: window)
        if parts.count >= 2 {
            result["success"] = false
            result["error"] = "The match is a container (\(Int(visible.width))x\(Int(visible.height))) holding "
                + "\(parts.count)\(parts.count >= Self.partsLimit ? "+" : "") controls, so a touch at its centre would "
                + "be a guess. Nothing was pressed. Target one of them: \(parts.prefix(6).joined(separator: ", ")). "
                + "inspect_screen with a filter gives their handles."
            result["controls"] = Array(parts.prefix(Self.partsLimit))
            result["trace"] = prefix + "touch:container(\(parts.count))"
            return result
        }
        var point = CGPoint(x: visible.midX, y: visible.midY)
        let hit = window.hitTest(point, with: nil)
        if let hit, !(hit === target.view || hit.isDescendant(of: target.view) || target.view.isDescendant(of: hit)),
           !presses(hit, for: target) {
            result["success"] = false
            result["error"] = "Something else is on top of the element at its centre (\(type(of: hit))); a finger "
                + "would press that. Tap it instead, or use touch at a clear spot."
            result["under"] = TouchTool.describeHit(hit)
            result["trace"] = prefix + "touch:covered"
            return result
        }
        // A label inside a button (a tab's title): press the button's centre,
        // not the label's, which sits near the button's edge.
        if let hit, let control = enclosingControl(from: hit, around: visible, in: window) {
            let frame = control.convert(control.bounds, to: window).intersection(window.bounds)
            point = CGPoint(x: frame.midX, y: frame.midY)
            result["pressed"] = TouchTool.describeHit(control)
        }
        do {
            try await TouchSynthesizer.tap(at: point, in: window)
        } catch {
            result["success"] = false
            result["error"] = "The touch could not be delivered: \(error)"
            result["trace"] = prefix + "touch:failed"
            return result
        }
        result["success"] = true
        result["via"] = "touch"
        result["point"] = ["x": point.x, "y": point.y]
        result["trace"] = prefix + "touch:delivered"
        result["note"] = "Delivered as a real touch; confirm it did what you meant with wait_for_element or inspect_screen."
        return result
    }

    static let partsLimit = 12

    /// The controls inside a match, named for a refusal: UIKit controls in its
    /// subtree, and SwiftUI buttons it publishes (a SwiftUI island has no
    /// UIControls, only accessibility elements with the button trait). Only
    /// ones within the match's visible frame; a control's insides count once.
    @MainActor
    static func interactiveParts(of view: UIView, within frame: CGRect, in window: UIWindow) -> [String] {
        var parts: [String] = []
        var seen = Set<ObjectIdentifier>()
        let area = frame.insetBy(dx: -1, dy: -1)
        func name(_ label: String?, _ id: String?, fallback: String) -> String {
            let l = label?.trimmingCharacters(in: .whitespacesAndNewlines)
            switch (l?.isEmpty == false ? l : nil, id?.isEmpty == false ? id : nil) {
            case let (l?, i?): return "\"\(l)\" (id \(i))"
            case let (l?, nil): return "\"\(l)\""
            case let (nil, i?): return "id \(i)"
            default: return fallback
            }
        }
        var stack: [UIView] = view.subviews
        while let cur = stack.popLast(), parts.count < partsLimit {
            guard !cur.isHidden, cur.alpha > 0.01, cur.isUserInteractionEnabled else { continue }
            if let control = cur as? UIControl {
                guard area.contains(control.convert(control.bounds, to: window)),
                      seen.insert(ObjectIdentifier(control)).inserted else { continue }
                parts.append(name(control.accessibilityLabel ?? ScreenElementFinder.descendantLabelText(of: control),
                                  control.accessibilityIdentifier, fallback: String(describing: type(of: control))))
                continue
            }
            stack.append(contentsOf: cur.subviews)
        }
        // SwiftUI: buttons live in the accessibility tree, not as UIControls.
        var budget = 400
        func visit(_ obj: NSObject, depth: Int) {
            guard depth < 40, budget > 0, parts.count < partsLimit else { return }
            budget -= 1
            if obj.isAccessibilityElement, obj.accessibilityTraits.contains(.button),
               !(obj is UIControl), seen.insert(ObjectIdentifier(obj)).inserted {
                let f = ScreenElementFinder.windowRect(fromScreen: obj.accessibilityFrame, in: window)
                if f.width > 0, f.height > 0, area.contains(f) {
                    parts.append(name(obj.accessibilityLabel, (obj as? UIAccessibilityIdentification)?.accessibilityIdentifier,
                                      fallback: "button"))
                }
            }
            if let els = obj.accessibilityElements as? [NSObject] {
                for e in els { visit(e, depth: depth + 1) }
            } else if let v = obj as? UIView {
                for sub in v.subviews where !sub.isHidden && sub.alpha > 0.01 && !(sub is UIControl) {
                    visit(sub, depth: depth + 1)
                }
            }
        }
        visit(view, depth: 0)
        return parts
    }

    /// Whether a view on top of the match is the match's own control drawn
    /// separately (on iOS 26 a tab's title is not inside its `_UITabButton`):
    /// a control carrying the same text, covering the match's centre.
    @MainActor
    private static func presses(_ hit: UIView, for target: ScreenElementFinder.Match) -> Bool {
        guard let control = sequence(first: hit, next: { $0.superview }).first(where: { $0 is UIControl }) else {
            return false
        }
        let text = (target.text ?? target.view.accessibilityLabel ?? "").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let label = control.accessibilityLabel else { return false }
        return label.caseInsensitiveCompare(text) == .orderedSame
    }

    /// The small control a finger at `frame` would press: the nearest UIControl
    /// from `hit` up that contains the match — not a screen-sized one.
    @MainActor
    private static func enclosingControl(from hit: UIView, around frame: CGRect, in window: UIWindow) -> UIControl? {
        for view in sequence(first: hit, next: { $0.superview }) {
            guard let control = view as? UIControl else { continue }
            let bounds = control.convert(control.bounds, to: window)
            let small = bounds.width * bounds.height <= window.bounds.width * window.bounds.height / 8
            return bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) && small ? control : nil
        }
        return nil
    }

    /// A system alert's buttons are private action views with no target/action, no
    /// gesture and no activatable accessibility element the ladder can reach — every
    /// path reported "found but not tappable", so a flow behind a `UIAlertController`
    /// could not be driven at all. When one is on screen and `text` names one of its
    /// actions, press it the way UIKit does: dismiss, then run the action's handler.
    /// nil = not an alert press; the normal ladder runs.
    @MainActor
    static func pressAlertAction(args: [String: Any]) -> [String: Any]? {
        guard args["handle"] == nil, args["id"] == nil,
              let text = (args["text"] as? String)?.trimmingCharacters(in: .whitespaces), !text.isEmpty,
              let alert = topPresentedAlert() else { return nil }
        let titled = alert.actions.filter { $0.isEnabled && $0.title != nil }
        var hits = titled.filter { $0.title!.caseInsensitiveCompare(text) == .orderedSame }
        if hits.isEmpty { hits = titled.filter { $0.title!.range(of: text, options: .caseInsensitive) != nil } }
        if hits.isEmpty { return nil }   // the text is elsewhere (e.g. the alert's message) — fall through
        let nth = args["nth"] as? Int ?? (hits.count == 1 ? 0 : -1)
        guard hits.indices.contains(nth) else {
            return ["success": false, "matched": hits.count,
                    "error": "Several alert buttons match '\(text)': \(hits.compactMap(\.title)). Pass the exact title or nth.",
                    "candidates": hits.compactMap(\.title)]
        }
        let action = hits[nth]
        // The handler is private (`_handler`). KVC on a missing key raises an ObjC
        // exception Swift can't catch, so check the ivar exists before asking for it.
        // Private, so compiled out of store builds (docs: app-store-private-apis.md,
        // agent-actuation): there the alert is dismissed and the tool says so.
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        #if DEBUG || RIPUL_DEVELOPER_BUILD
        let handlerKnown = class_getInstanceVariable(UIAlertAction.self, "_handler") != nil
        let handler = handlerKnown
            ? (action.value(forKey: "handler") as AnyObject?).map { unsafeBitCast($0, to: Handler.self) }
            : nil
        #else
        let handlerKnown = false
        let handler: Handler? = nil
        #endif
        alert.dismiss(animated: true) { handler?(action) }
        ScreenSnapshotStore.shared.invalidate()
        if !handlerKnown {
            return ["success": false, "via": "alertAction",
                    "error": "Dismissed the alert, but this iOS version hides alert handlers — '\(action.title ?? "")' did not run its action."]
        }
        return ["success": true, "via": "alertAction", "activated": action.title as Any,
                "element": ["class": "UIAlertAction", "role": "button", "text": action.title as Any,
                            "alert": alert.title as Any]]
    }

    /// The alert at the top of the host window's presentation chain, if that's what is showing.
    @MainActor
    static func topPresentedAlert() -> UIAlertController? {
        var top = ScreenElementFinder.hostWindow()?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top as? UIAlertController
    }

    /// Walk the accessibility tree under `view` (elements array / container
    /// protocol / subviews — same traversal as the inspector) and FIND the
    /// element matching the requested id or text. Find-only, no activation —
    /// this is the resolve stage's discovery primitive; `actuate` performs
    /// the activation on the returned element. Only names something it can
    /// NAME: the matched element, or the single element the view exposes —
    /// never "the first of many".
    /// `strict`: require a real id/text match. The default allows a lone
    /// accessibility element in the subtree to stand in for the match, which is
    /// right when the caller already resolved THIS view as the element — and
    /// wrong when climbing ancestors, where the one element found may belong to
    /// something else entirely.
    /// `accept`: an extra veto on a matched element — used by the ancestor
    /// climb to refuse an element that is far larger than what was aimed at,
    /// and by the island rung to require the element level with the point.
    static func findAccessibilityElement(in view: UIView, id: String?, text: String?,
                                         strict: Bool = false,
                                         accept: ((NSObject) -> Bool)? = nil) -> NSObject? {
        let hasId = id?.isEmpty == false
        let hasText = text?.isEmpty == false
        let hasQuery = hasId || hasText
        if !hasQuery && strict { return nil }

        let trimmedText = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        var matched: [NSObject] = []
        var all: [NSObject] = []
        func leafMatches(_ el: NSObject) -> Bool {
            if let id, hasId,
               let eid = InspectedView.objectAccessibilityIdentifier(el),
               eid.caseInsensitiveCompare(id) == .orderedSame { return true }
            if let text, hasText {
                let label = el.accessibilityLabel
                let value = el.accessibilityValue
                if let label, let value {
                    let hay = label + " " + value
                    if hay.range(of: text, options: .caseInsensitive) != nil { return true }
                } else if let s = label ?? value {
                    if s.range(of: text, options: .caseInsensitive) != nil { return true }
                }
            }
            return false
        }
        func visit(_ obj: NSObject, depth: Int) {
            if depth > 60 || all.count > 300 { return }
            if !hasQuery && all.count >= 2 { return }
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
                for c in children {
                    visit(c, depth: depth + 1)
                    if !hasQuery && all.count >= 2 { return }
                }
                return
            }
            if obj.isAccessibilityElement {
                all.append(obj)
                if hasQuery && leafMatches(obj) { matched.append(obj) }
                return
            }
            if let v = obj as? UIView {
                for sub in v.subviews where !sub.isHidden && sub.alpha > 0.01 {
                    visit(sub, depth: depth + 1)
                    if !hasQuery && all.count >= 2 { return }
                }
            }
        }
        visit(view, depth: 0)
        // Exact before substring, buttons before prose: text="Done" matched a hint
        // reading "Done keeps changes on this phone…" ahead of the Done button, and the
        // ladder declined the hint and never pressed the button. Tree order breaks ties.
        func rank(_ el: NSObject) -> Int {
            if let id, hasId, let eid = InspectedView.objectAccessibilityIdentifier(el),
               eid.caseInsensitiveCompare(id) == .orderedSame { return 0 }
            if let trimmedText, hasText,
               let label = el.accessibilityLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
               label.caseInsensitiveCompare(trimmedText) == .orderedSame { return 0 }
            return el.accessibilityTraits.contains(.button) ? 1 : 2
        }
        let ranked = matched.enumerated()
            .sorted { rank($0.element) != rank($1.element) ? rank($0.element) < rank($1.element) : $0.offset < $1.offset }
            .map(\.element)
        let candidates = ranked.isEmpty && !strict && all.count == 1 ? all : ranked
        return candidates.first(where: { accept?($0) ?? true })
    }

    /// Invoke a tap gesture recognizer's registered target/action pairs with the
    /// recognizer as the argument — indistinguishable from a real finger tap to
    /// the receiving code. Returns false if the private introspection fails.
    ///
    /// Reads `_targets` / `_target` / `_action` via the ObjC runtime, NOT KVC:
    /// `UIGestureRecognizerTarget` raises `NSUnknownKeyException` for
    /// `value(forKey: "action")` (KVC cannot box a SEL ivar), and an ObjC
    /// exception through Swift terminates the app. Runtime lookups return nil
    /// on any mismatch instead of throwing. Verified on the iOS 26 SDK.
    static func fireTapTargets(of gesture: UITapGestureRecognizer) -> Bool {
        // Private fields: compiled out of store builds (agent-actuation), where
        // the tool reports that it can't press the control instead.
        #if DEBUG || RIPUL_DEVELOPER_BUILD
        guard let targetsIvar = class_getInstanceVariable(UIGestureRecognizer.self, "_targets"),
              let records = object_getIvar(gesture, targetsIvar) as? [NSObject], !records.isEmpty else { return false }
        var fired = false
        for record in records {
            guard let targetIvar = class_getInstanceVariable(type(of: record), "_target"),
                  let target = object_getIvar(record, targetIvar) as? NSObject,
                  let actionIvar = class_getInstanceVariable(type(of: record), "_action") else { continue }
            // SEL ivar: raw pointer-sized load at the ivar's offset — object_getIvar
            // would treat the SEL as an object and over-release garbage.
            let base = UnsafeRawPointer(Unmanaged.passUnretained(record).toOpaque())
            guard let rawSel = base.load(fromByteOffset: ivar_getOffset(actionIvar), as: Optional<UnsafeRawPointer>.self) else { continue }
            let action = unsafeBitCast(rawSel, to: Selector.self)
            _ = target.perform(action, with: gesture)
            fired = true
        }
        return fired
        #else
        return false
        #endif
    }
}

// MARK: - type_text

public struct TypeTextTool: NativeTool {
    public let name = "type_text"
    public let description = "Enter text into a text field in the host app (UITextField/UITextView, incl. the "
        + "UIKit field behind a SwiftUI TextField). Addressing mirrors tap_element: handle (preferred) > "
        + "id/field/role/class ANDed together, optionally scoped by 'within' — role=\"field\" matches text "
        + "inputs directly. Replaces the content by default; set append to add to it. Fires editingChanged "
        + "so bindings and validation react exactly as to real typing."
    public let inputSchema: [String: Any] = ToolSchema.object(
        .string("handle", "Handle from the last inspect_screen — types into exactly that element's field (preferred)"),
        .selector("within", "Anchor container: search only inside its subtree, e.g. {text:\"Sign in\"} for the form"),
        .string("id", "Accessibility id of the text field"),
        .string("field", "Placeholder or current text of the field to match (substring)"),
        .stringEnum("role", "Element role — \"field\" matches text inputs", values: ScreenElementFinder.roleVocabulary),
        .string("class", "Class-name substring (e.g. \"TextField\")"),
        .integer("nth", "0-based ordinal when several disjoint elements match (last resort)"),
        .string("text", "The text to enter (required)", required: true),
        .bool("append", "Append to the existing content instead of replacing it (default false)")
    )

    /// SDK-internal — see `RipulDeveloperOnlyTool`.
    init() {}

    @MainActor
    public func execute(args: [String: Any]) async throws -> Any {
        try SecureInputProtection.checkScreen()
        guard let text = args["text"] as? String else {
            return ["success": false, "error": "text is required"]
        }
        let append = args["append"] as? Bool ?? false

        // Match on `field` (placeholder/current content) — `text` is the payload.
        let target: ScreenElementFinder.Match
        switch ScreenElementFinder.resolveTarget(args: args, textPredicateKey: "field") {
        case .failure(let error): return error
        case .target(let m, _): target = m
        }

        let outcome = ScreenActuationEngine.performType(on: target.view, text: text, append: append)
        if outcome.success {
            return ["success": true, "appended": append, "element": ScreenElementFinder.describe(target)]
        }
        return ["success": false, "element": ScreenElementFinder.describe(target), "error": outcome.error as Any]
    }

    /// The text-input view at or below (or immediately above) the matched element.
    static func textInput(in view: UIView) -> TextInputBox? {
        if let box = TextInputBox(view) { return box }
        for sub in view.subviews {
            if let box = textInput(in: sub) { return box }
        }
        // SwiftUI fields: the match may be a wrapper whose sibling/child chain
        // holds the real input — also check up to 2 levels of descendants.
        for sub in view.subviews {
            for sub2 in sub.subviews {
                if let box = TextInputBox(sub2) { return box }
            }
        }
        return nil
    }

    /// Uniform text set/read over UITextField / UITextView.
    struct TextInputBox {
        let view: UIView
        let currentText: String
        let setText: (String) -> Void

        init?(_ view: UIView) {
            if let field = view as? UITextField {
                self.view = field
                currentText = field.text ?? ""
                setText = { new in
                    field.text = new
                    field.sendActions(for: .editingChanged)
                }
                return
            }
            if let tv = view as? UITextView {
                self.view = tv
                currentText = tv.text ?? ""
                setText = { new in
                    // Through UIKeyInput, not `.text =`: assigning the property skips the
                    // delegate, and a multi-line SwiftUI TextField (`axis: .vertical`, a
                    // UITextView) binds through its delegate — the field showed the new
                    // text while the binding kept the old. insertText runs
                    // shouldChangeText/textViewDidChange exactly as typing does.
                    tv.selectedRange = NSRange(location: 0, length: (tv.text as NSString? ?? "").length)
                    if new.isEmpty {
                        if tv.selectedRange.length > 0 { tv.deleteBackward() }
                    } else {
                        tv.insertText(new)
                    }
                    if tv.text != new {   // a delegate refused or rewrote it — set it, and say so the old way
                        tv.text = new
                        tv.delegate?.textViewDidChange?(tv)
                        NotificationCenter.default.post(name: UITextView.textDidChangeNotification, object: tv)
                    }
                }
                return
            }
            return nil
        }
    }
}

// MARK: - scroll_element

public struct ScrollElementTool: NativeTool {
    public let name = "scroll_element"
    public let description = "Scroll a container in the host app (list, scroll view) by a fraction of its "
        + "visible height. Address it like tap_element (handle > id/text/role/class ANDed, optional 'within') "
        + "— role=\"list\" matches tables/collections directly; matching any element scrolls its enclosing "
        + "scroll view. With no addressing at all, the first scroll view on screen is used. Use inspect_screen "
        + "to see what's visible, scroll, then inspect again."
    public let inputSchema: [String: Any] = ToolSchema.object(
        .string("handle", "Handle from the last inspect_screen — scrolls that element's enclosing scroll view (preferred)"),
        .selector("within", "Anchor container: search only inside its subtree"),
        .string("id", "Accessibility id of the scroll container or an element inside it"),
        .string("text", "Visible text of an element inside the container (substring)"),
        .stringEnum("role", "Element role — \"list\" matches tables/collections, \"scrollView\" any scroll container", values: ScreenElementFinder.roleVocabulary),
        .string("class", "Class-name substring (e.g. \"TableView\")"),
        .integer("nth", "0-based ordinal when several disjoint elements match (last resort)"),
        .string("direction", "up | down | left | right (default down; 'up' scrolls toward the top)"),
        .number("amount", "Fraction of the visible size to scroll by, 0.1–2.0 (default 0.8)")
    )

    /// SDK-internal — see `RipulDeveloperOnlyTool`.
    init() {}

    @MainActor
    public func execute(args: [String: Any]) async throws -> Any {
        try SecureInputProtection.checkScreen()
        let direction = (args["direction"] as? String ?? "down").lowercased()
        let amount = min(max(args["amount"] as? Double ?? 0.8, 0.1), 2.0)

        // Resolve the scroll view: enclosing for a matched element, else (no
        // addressing at all) the first visible one on screen.
        var scrollView: UIScrollView?
        let hasAddressing = ["handle", "within", "id", "text", "role", "class"].contains { args[$0] != nil }
        if hasAddressing {
            switch ScreenElementFinder.resolveTarget(args: args) {
            case .failure(let error): return error
            case .target(let m, _):
                scrollView = m.view as? UIScrollView ?? Self.enclosingScrollView(of: m.view)
                if scrollView == nil {
                    return ["success": false, "element": ScreenElementFinder.describe(m),
                            "error": "Element resolved, but it isn't inside a scroll view."]
                }
            }
        } else if let window = ScreenElementFinder.hostWindow() {
            scrollView = Self.firstScrollView(in: window.rootViewController?.view ?? window)
        }
        guard let sv = scrollView else {
            return ["success": false, "error": "No scroll view found. Pass the id of an element inside the list."]
        }

        let outcome = ScreenActuationEngine.performScroll(on: sv, direction: direction, amount: amount)
        return ["success": true,
                "scrolledTo": ["x": Double(outcome.offset.x), "y": Double(outcome.offset.y)],
                "contentSize": ["w": Double(outcome.contentSize.width), "h": Double(outcome.contentSize.height)]]
    }

    static func enclosingScrollView(of view: UIView) -> UIScrollView? {
        var v = view.superview
        while let cur = v {
            if let sv = cur as? UIScrollView { return sv }
            v = cur.superview
        }
        return nil
    }

    private static func firstScrollView(in view: UIView) -> UIScrollView? {
        if let sv = view as? UIScrollView, !sv.isHidden && sv.alpha > 0.01 { return sv }
        for sub in view.subviews {
            if let found = firstScrollView(in: sub) { return found }
        }
        return nil
    }
}

// MARK: - Locating a named element (for callers that are not actuation)

/// Find a control by the identity stamp it already carries.
///
/// WAC stamps every interactive control `<screen>.<element>` — accessibilityIdentifier,
/// `instrumentComponent` or `uiKitIdentifier` — enforced by CI and audited to zero
/// anonymous controls in the View Explorer. That makes the stamp a usable ADDRESS for
/// things other than automation: pointing a first-run tip at a control whose screen never
/// explicitly published it as an anchor, say.
///
/// Deliberately the same resolver `tap_element` uses, so anything the automation tools can
/// reach is reachable here — including SwiftUI controls whose identifier lands on a
/// published accessibility element rather than on a view.
@available(iOS 13.0, *)
public enum RipulElementLocator {

    public struct Located {
        /// The view to attach to.
        public let view: UIView
        /// The element's rect in `view`'s OWN coordinate space, set only when the match
        /// came through a published accessibility element whose host is a whole SwiftUI
        /// island. Anything spatial must prefer it over the view's bounds — aiming at a
        /// 440x894 island's centre is the exact misfire this field exists to prevent.
        public let rect: CGRect?
    }

    /// The best match for `identifier`, or nil when nothing on screen carries it.
    /// Results are ranked by how strongly a view claims to BE the thing the id names, so
    /// the first is the answer (same contract the actuation tools rely on).
    @MainActor
    public static func first(identifier: String) -> Located? {
        guard !identifier.isEmpty,
              let match = ScreenElementFinder.find(id: identifier, text: nil).first else {
            return nil
        }
        // elementFrame is in WINDOW coordinates; `convert(_:from: nil)` brings it into the
        // view's space, which is what a popover sourceRect wants.
        return Located(view: match.view,
                       rect: match.elementFrame.map { match.view.convert($0, from: nil) })
    }

    /// Whether anything on screen currently carries `identifier`.
    @MainActor
    public static func exists(identifier: String) -> Bool { first(identifier: identifier) != nil }
}

#endif
