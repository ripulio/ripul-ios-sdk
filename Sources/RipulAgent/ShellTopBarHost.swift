import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Coordinates a single persistent shell-level `GlassTopBar` across compact tabs
/// (the top-edge twin of `WorkspaceBar` at the bottom).
///
/// Screens keep calling `.ripulTopBarInset { GlassTopBar(...) }` or mounting
/// `GlassTopBar` directly. When a `RipulShellTopBarHost` is enabled in the
/// environment and the `GlassTopBar` is an eligible tab root (not a sheet,
/// popover, or covered NavigationStack root), `GlassTopBar` publishes its spec
/// to this host and reserves only empty space locally.
///
/// `RipulShellTopBarOverlay` is the ONLY view that observes this object, so
/// per-tab bar updates never re-run `ContentView.body` or sibling tabs.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
@Observable
public final class RipulShellTopBarHost {
    /// True when the shell owns the top bar (single-column / compact iPhone
    /// layouts where `ChatOwnLayer.oneBar` keeps shell overlays above every tab).
    /// False on wide split views (iPad / Catalyst / open Duo landscape) and when
    /// disabled: every screen then draws its own local `GlassTopBar` unchanged.
    public var enabled: Bool = false

    /// The currently displayed tab route (e.g. `"home"`, `"agent"`, `"files"`).
    public var activeRoute: String = ""

    /// Tab routes whose top-bar edge buttons (leading, action, overflow menu)
    /// are hosted vertically in the closed iPhone Duo portrait side rail via
    /// `DuoSharedBar`, letting the top bar draw a single uncramped title lozenge.
    public var railHostedRoutes: Set<String> = []

    /// Incremented whenever the active route's published spec changes, so the
    /// overlay leaf refreshes cleanly without exposing non-Equatable closures to
    /// parent bodies.
    public private(set) var revision: Int = 0

    /// Registered spec stacks keyed by route. Stored as plain (ignored) storage
    /// so background tabs updating their specs never invalidate the overlay
    /// unless they are the active route. Using a stack per route lets pushed
    /// `GlassTopBar` screens (such as Machine -> Console or Chat -> File Viewer)
    /// take ownership cleanly and return to the underlying root on pop without
    /// losing or flickering the root's entry.
    @ObservationIgnored private var stacks: [String: [Entry]] = [:]

    /// Routes that have mounted at least one real `GlassTopBar`, so once their
    /// stack empties (e.g. `SlideDetailScreen` hiding its bar for a full-screen
    /// detail viewer), the cold-launch fallback never leaks back on top.
    @ObservationIgnored private var mountedRoutes: Set<String> = []

    /// Optional fallback descriptors for tabs that have not yet mounted on a
    /// cold launch, avoiding a 1-frame empty bar flash on first tap.
    @ObservationIgnored private var fallbacks: [String: RipulShellTopBarFallback] = [:]

    /// Deferred disappear removals keyed by `sourceId`, cancelled immediately
    /// if the same bar reappears on the same turn (e.g. `ChatOwnLayer` moving
    /// its hosting controller between its tab slot and `.overCurrentContext` cover).
    @ObservationIgnored private var pendingDisappears: [UUID: DispatchWorkItem] = [:]

    /// Last visible spec retained outside SwiftUI `@State` so fading out a shell
    /// bar keeps its controls intact without triggering a second `RipulShellTopBarOverlay`
    /// body pass via `.onChange` on every tab switch.
    @ObservationIgnored private var lastVisibleSpec: RipulShellTopBarSpec?

    private struct Entry {
        let sourceId: UUID
        var spec: RipulShellTopBarSpec
        var pushedHidden: Bool = false
    }

    public init() {}

    /// Seed lightweight fallback titles/icons for cold first-visit tabs.
    public func setFallbacks(_ map: [String: RipulShellTopBarFallback]) {
        fallbacks = map
    }

    /// Switch the active route, driving the cross-tab Liquid Glass morph.
    public func setActiveRoute(_ route: String, animation: Animation? = .spring(response: 0.42, dampingFraction: 0.84)) {
        guard activeRoute != route else { return }
        if let animation {
            withAnimation(animation) {
                activeRoute = route
            }
        } else {
            activeRoute = route
        }
    }

    /// Update the live action/view closures for an already-published entry
    /// without mutating observed state during `body`.
    func refreshClosures(_ closures: RipulShellTopBarClosures, sourceId: UUID, for route: String) {
        guard var stack = stacks[route],
              let idx = stack.firstIndex(where: { $0.sourceId == sourceId }) else { return }
        stack[idx].spec.closures = closures
        stacks[route] = stack
    }

    /// Publish or update a screen's top-bar specification for `route`.
    /// When `promoteToTop` is true (e.g. a root view popping back to the top of
    /// its `NavigationStack`), brings `sourceId` back to the top of `route`'s stack.
    func publish(
        _ spec: RipulShellTopBarSpec,
        sourceId: UUID,
        for route: String,
        promoteToTop: Bool = false,
        animation: Animation? = nil
    ) {
        pendingDisappears.removeValue(forKey: sourceId)?.cancel()
        var stack = stacks[route] ?? []
        let previousTop = stack.last
        let changed: Bool

        if let idx = stack.firstIndex(where: { $0.sourceId == sourceId }) {
            let wasTop = idx == stack.count - 1
            let existing = stack[idx]
            let entryChanged = existing.spec.fingerprint != spec.fingerprint || existing.pushedHidden
            let updated = Entry(sourceId: sourceId, spec: spec, pushedHidden: false)
            if promoteToTop && !wasTop {
                stack.remove(at: idx)
                stack.append(updated)
                changed = true
            } else {
                stack[idx] = updated
                changed = wasTop && entryChanged
            }
        } else {
            stack.append(Entry(sourceId: sourceId, spec: spec, pushedHidden: false))
            changed = previousTop?.spec.fingerprint != spec.fingerprint || previousTop?.pushedHidden == true || previousTop == nil
        }

        mountedRoutes.insert(route)
        stacks[route] = stack
        guard changed, route == activeRoute else { return }
        if let animation {
            withAnimation(animation) {
                revision &+= 1
            }
        } else {
            revision &+= 1
        }
    }

    /// Hide this entry while a native-header detail view is pushed on top of its
    /// `NavigationStack`. If another `GlassTopBar` sits above `sourceId` on the
    /// stack (e.g. Machine -> Console), only the hidden underlying entry updates
    /// so the active child bar stays visible.
    func setPushedHidden(_ hidden: Bool, sourceId: UUID, for route: String) {
        guard var stack = stacks[route],
              let idx = stack.firstIndex(where: { $0.sourceId == sourceId }) else { return }
        guard stack[idx].pushedHidden != hidden else { return }
        stack[idx].pushedHidden = hidden
        stacks[route] = stack
        let isTop = idx == stack.count - 1
        guard isTop, route == activeRoute else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            revision &+= 1
        }
    }

    /// Deferred cleanup on `onDisappear`: if `route` is still active on the next
    /// run-loop tick, removes `sourceId` from the stack so either an underlying
    /// bar takes over or (when `SlideDetailScreen` hides its bar for
    /// `detailHasOwnHeader`) the shell bar fades out. Switching tabs leaves
    /// background routes untouched so their entries stay warm for instant morphs.
    func scheduleDisappearCheck(sourceId: UUID, for route: String) {
        guard route == activeRoute else { return }
        pendingDisappears.removeValue(forKey: sourceId)?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingDisappears.removeValue(forKey: sourceId)
            guard self.activeRoute == route else { return }
            guard var stack = self.stacks[route],
                  let idx = stack.firstIndex(where: { $0.sourceId == sourceId }) else { return }
            let wasTop = idx == stack.count - 1
            stack.remove(at: idx)
            if stack.isEmpty {
                self.stacks.removeValue(forKey: route)
            } else {
                self.stacks[route] = stack
            }
            guard wasTop else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                self.revision &+= 1
            }
        }
        pendingDisappears[sourceId] = work
        DispatchQueue.main.async(execute: work)
    }

    /// Immediately remove `sourceId` from `route`'s stack (e.g. if a view turns
    /// out to live inside a modal sheet).
    func withdraw(sourceId: UUID, for route: String) {
        pendingDisappears.removeValue(forKey: sourceId)?.cancel()
        guard var stack = stacks[route],
              let idx = stack.firstIndex(where: { $0.sourceId == sourceId }) else { return }
        let wasTop = idx == stack.count - 1
        stack.remove(at: idx)
        if stack.isEmpty {
            stacks.removeValue(forKey: route)
        } else {
            stacks[route] = stack
        }
        guard wasTop, route == activeRoute else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            revision &+= 1
        }
    }

    /// Current resolved spec for `activeRoute`, or nil when the active route has
    /// no top bar (Browser, Remote Tabs, pushed native detail, or hidden list bar).
    func activeSpec() -> RipulShellTopBarSpec? {
        _ = revision
        let route = activeRoute
        guard enabled, !route.isEmpty else {
            if !enabled { lastVisibleSpec = nil }
            return nil
        }
        if let top = stacks[route]?.last {
            if top.pushedHidden || top.spec.hidden { return nil }
            lastVisibleSpec = top.spec
            return top.spec
        }
        if !mountedRoutes.contains(route), let fallback = fallbacks[route] {
            let spec = fallback.makeSpec()
            lastVisibleSpec = spec
            return spec
        }
        return nil
    }

    /// Resolves both the spec to render (retaining `lastVisibleSpec` while fading out)
    /// and its visibility in a single read with zero `@State` feedback loops.
    func resolvedDisplaySpec() -> (spec: RipulShellTopBarSpec?, visible: Bool) {
        let live = activeSpec()
        if let live {
            return (live, enabled)
        }
        return (enabled ? lastVisibleSpec : nil, false)
    }

    /// True when the active route's top-bar edge controls are hosted in the
    /// vertical Duo side rail rather than flanking the top lozenge.
    func hostsEdgeControlsInRail(route: String, spec: RipulShellTopBarSpec) -> Bool {
        railHostedRoutes.contains(route) && !spec.hasTrailingOuter
    }

    /// Edge controls (leading, action + popover, overflow menu) for `route`
    /// when `railHostedRoutes` lifts them into the closed Duo's portrait side rail.
    /// Reads `revision` so `DuoSharedBarContainer` redraws on mode/session changes
    /// without invalidating `ContentView.body`.
    public func railControls(for route: String) -> RipulShellRailControlSpec? {
        _ = revision
        guard enabled,
              railHostedRoutes.contains(route),
              let top = stacks[route]?.last,
              !top.pushedHidden,
              !top.spec.hidden,
              !top.spec.hasTrailingOuter else {
            return nil
        }
        let spec = top.spec
        let hasLeading = spec.showLeading && spec.closures.onLeading != nil
        let hasAction = spec.actionIcon != nil && spec.closures.onAction != nil
        let actionPopover = spec.closures.actionPopover
        let controls = RipulShellRailControlSpec(
            leadingIcon: hasLeading ? spec.leadingIcon : nil,
            leadingLabel: spec.leadingAccessibilityLabel ?? (spec.leadingIcon == "xmark" ? "Close" : "Back"),
            leadingIdentifier: spec.leadingIdentifier,
            onLeading: hasLeading ? spec.closures.onLeading : nil,
            actionIcon: hasAction ? spec.actionIcon : nil,
            actionLabel: spec.actionLabel ?? "Action",
            onAction: hasAction ? spec.closures.onAction : nil,
            actionPopoverPresented: hasAction ? actionPopover?.isPresented : nil,
            actionPopoverView: hasAction ? actionPopover.map { pop in { AnyView(pop) } } : nil,
            showsMenu: spec.showsMenu,
            onMenuOpen: spec.closures.onMenuOpen,
            menu: spec.closures.menu
        )
        return controls.buttonCount > 0 ? controls : nil
    }
}

/// Snapshot of a top bar's edge buttons exposed to the closed iPhone Duo side rail.
@available(iOS 17.0, macOS 14.0, *)
public struct RipulShellRailControlSpec {
    public let leadingIcon: String?
    public let leadingLabel: String
    public let leadingIdentifier: String
    public let onLeading: (() -> Void)?

    public let actionIcon: String?
    public let actionLabel: String
    public let onAction: (() -> Void)?
    public let actionPopoverPresented: Binding<Bool>?
    public let actionPopoverView: (() -> AnyView)?

    public let showsMenu: Bool
    public let onMenuOpen: (() -> Void)?
    public let menu: () -> AnyView

    public var buttonCount: Int {
        (onLeading != nil ? 1 : 0)
            + (actionIcon != nil && onAction != nil ? 1 : 0)
            + (showsMenu ? 1 : 0)
    }
}

/// Lightweight first-visit fallback for a tab whose `GlassTopBar` has not
/// mounted yet.
@available(iOS 17.0, macOS 14.0, *)
public struct RipulShellTopBarFallback {
    public let title: String
    public let leadingIcon: String
    public let showLeading: Bool
    public let onLeading: (() -> Void)?
    public let screenKey: String?
    public let screenTip: ((String) -> AnyView)?

    public init(
        title: String,
        leadingIcon: String = "line.3.horizontal",
        showLeading: Bool = true,
        onLeading: (() -> Void)? = nil,
        screenKey: String? = nil,
        screenTip: ((String) -> AnyView)? = nil
    ) {
        self.title = title
        self.leadingIcon = leadingIcon
        self.showLeading = showLeading
        self.onLeading = onLeading
        self.screenKey = screenKey
        self.screenTip = screenTip
    }

    func makeSpec() -> RipulShellTopBarSpec {
        RipulShellTopBarSpec(
            title: title,
            subtitle: nil,
            scope: nil,
            leadingIcon: leadingIcon,
            showLeading: showLeading,
            leadingIdentifier: "GlassTopBar.leadingButton",
            leadingAccessibilityLabel: nil,
            screenKey: screenKey,
            actionIcon: nil,
            actionLabel: nil,
            centerInPill: true,
            centerOwnsPadding: false,
            centerExpanded: false,
            centerIdentifier: nil,
            centerInset: nil,
            switcherEnabled: true,
            showsMenu: false,
            menuKey: nil,
            hasCustomCenter: false,
            hasTrailingAccessory: false,
            hasTrailingOuter: false,
            hasScreenTip: screenKey != nil && screenTip != nil,
            usesRailGutters: false,
            hidden: false,
            customRevision: "",
            closures: RipulShellTopBarClosures(
                onLeading: onLeading,
                onAction: nil,
                onMenuOpen: nil,
                onTapTitle: nil,
                onDoubleTapTitle: nil,
                screenTip: screenTip,
                customCenter: nil,
                trailingAccessory: nil,
                trailingOuter: nil,
                menu: { AnyView(EmptyView()) }
            )
        )
    }
}

/// Action and view-builder closures carried alongside a published top-bar spec.
struct RipulShellTopBarClosures {
    var titlePopover: GlassTopBarPopover? = nil
    var actionPopover: GlassTopBarPopover? = nil
    var onLeading: (() -> Void)?
    var onAction: (() -> Void)?
    var onMenuOpen: (() -> Void)?
    var onTapTitle: (() -> Void)?
    var onDoubleTapTitle: (() -> Void)?
    var screenTip: ((String) -> AnyView)?
    var customCenter: (() -> AnyView)?
    var trailingAccessory: (() -> AnyView)?
    var trailingOuter: (() -> AnyView)?
    var menu: () -> AnyView
}

/// Snapshot of a `GlassTopBar`'s visual configuration published to `RipulShellTopBarHost`.
struct RipulShellTopBarSpec {
    struct Fingerprint: Equatable {
        let title: String
        let subtitle: String?
        let scopeCurrentId: String?
        let scopeTitle: String?
        let scopeIcon: String?
        let scopeDetail: String?
        let scopeCurrentIsTitle: Bool
        let scopeOptionCount: Int
        let scopeTicks: Set<String>?
        let leadingIcon: String
        let showLeading: Bool
        let leadingIdentifier: String
        let leadingAccessibilityLabel: String?
        let screenKey: String?
        let actionIcon: String?
        let actionLabel: String?
        let centerInPill: Bool
        let centerOwnsPadding: Bool
        let centerExpanded: Bool
        let centerIdentifier: String?
        let centerInset: CGFloat?
        let switcherEnabled: Bool
        let showsMenu: Bool
        let menuKey: String?
        let hasCustomCenter: Bool
        let hasTrailingAccessory: Bool
        let hasTrailingOuter: Bool
        let hasScreenTip: Bool
        let usesRailGutters: Bool
        let hidden: Bool
        let customRevision: String
    }

    let title: String
    let subtitle: String?
    let scope: GlassTopBarScope?
    let leadingIcon: String
    let showLeading: Bool
    let leadingIdentifier: String
    let leadingAccessibilityLabel: String?
    let screenKey: String?
    let actionIcon: String?
    let actionLabel: String?
    let centerInPill: Bool
    let centerOwnsPadding: Bool
    let centerExpanded: Bool
    let centerIdentifier: String?
    let centerInset: CGFloat?
    let switcherEnabled: Bool
    let showsMenu: Bool
    let menuKey: String?
    let hasCustomCenter: Bool
    let hasTrailingAccessory: Bool
    let hasTrailingOuter: Bool
    let hasScreenTip: Bool
    let usesRailGutters: Bool
    let hidden: Bool
    let customRevision: String
    var closures: RipulShellTopBarClosures

    var fingerprint: Fingerprint {
        Fingerprint(
            title: title,
            subtitle: subtitle,
            scopeCurrentId: scope?.current.id,
            scopeTitle: scope?.current.title,
            scopeIcon: scope?.current.icon,
            scopeDetail: scope?.detail,
            scopeCurrentIsTitle: scope?.currentIsTitle ?? false,
            scopeOptionCount: scope?.options.count ?? 0,
            scopeTicks: scope?.ticks?.ticked,
            leadingIcon: leadingIcon,
            showLeading: showLeading,
            leadingIdentifier: leadingIdentifier,
            leadingAccessibilityLabel: leadingAccessibilityLabel,
            screenKey: screenKey,
            actionIcon: actionIcon,
            actionLabel: actionLabel,
            centerInPill: centerInPill,
            centerOwnsPadding: centerOwnsPadding,
            centerExpanded: centerExpanded,
            centerIdentifier: centerIdentifier,
            centerInset: centerInset,
            switcherEnabled: switcherEnabled,
            showsMenu: showsMenu,
            menuKey: menuKey,
            hasCustomCenter: hasCustomCenter,
            hasTrailingAccessory: hasTrailingAccessory,
            hasTrailingOuter: hasTrailingOuter,
            hasScreenTip: hasScreenTip,
            usesRailGutters: usesRailGutters,
            hidden: hidden,
            customRevision: customRevision
        )
    }
}

// MARK: - Environment keys

private struct RipulShellTopBarHostKey: EnvironmentKey {
    static let defaultValue: AnyObject? = nil
}

private struct RipulShellTopBarRouteKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct RipulShellTopBarHiddenKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

private struct RipulShellTopBarAnimationKey: EnvironmentKey {
    static let defaultValue: Animation? = nil
}

private struct RipulShellTopBarRevisionKey: EnvironmentKey {
    static let defaultValue: String = ""
}

public extension EnvironmentValues {
    /// Type-erased storage readable from `@available(iOS 15.0, *)` views.
    var ripulShellTopBarRaw: AnyObject? {
        get { self[RipulShellTopBarHostKey.self] }
        set { self[RipulShellTopBarHostKey.self] = newValue }
    }

    /// Shared shell top-bar host for compact cross-tab Liquid Glass morphing.
    /// Nil outside the first-party compact shell (e.g. standalone SDK hosts,
    /// Catalyst, or wide split layouts).
    @available(iOS 17.0, macOS 14.0, *)
    var ripulShellTopBar: RipulShellTopBarHost? {
        get { self[RipulShellTopBarHostKey.self] as? RipulShellTopBarHost }
        set { self[RipulShellTopBarHostKey.self] = newValue }
    }

    /// Tab route key under which descendant `GlassTopBar`s publish to `ripulShellTopBar`.
    var ripulShellTopBarRoute: String? {
        get { self[RipulShellTopBarRouteKey.self] }
        set { self[RipulShellTopBarRouteKey.self] = newValue }
    }

    /// When true, a shell-hosted `GlassTopBar` suppresses the shared bar while
    /// its route is active (e.g. closed iPhone Duo portrait Agents list).
    var ripulShellTopBarHidden: Bool {
        get { self[RipulShellTopBarHiddenKey.self] }
        set { self[RipulShellTopBarHiddenKey.self] = newValue }
    }

    /// Optional explicit animation used when a screen publishes a same-route
    /// bar state change (e.g. Agents list <-> chat or expanded chat title).
    var ripulShellTopBarAnimation: Animation? {
        get { self[RipulShellTopBarAnimationKey.self] }
        set { self[RipulShellTopBarAnimationKey.self] = newValue }
    }

    /// Extra revision key for screens with custom center content (such as
    /// `RipulAgentScreen`) so the shell bar re-renders when session/mode state
    /// changes inside the custom center builder.
    var ripulShellTopBarRevision: String {
        get { self[RipulShellTopBarRevisionKey.self] }
        set { self[RipulShellTopBarRevisionKey.self] = newValue }
    }
}

// MARK: - Shell overlay view (renders the single persistent GlassTopBar)

#if os(iOS)
/// Leaf view mounted above `TabView` (inside `SidebarDragContainer`) that renders
/// ONE persistent `GlassTopBar` across all compact tabs so titles, scopes,
/// leading buttons, action buttons, and menus Liquid Glass morph smoothly on
/// every tab switch.
@available(iOS 17.0, *)
public struct RipulShellTopBarOverlay: View {
    let host: RipulShellTopBarHost
    let topChrome: WindowTopChromeClearance

    public init(host: RipulShellTopBarHost, topChrome: WindowTopChromeClearance) {
        self.host = host
        self.topChrome = topChrome
    }

    public var body: some View {
        let resolved = host.resolvedDisplaySpec()
        let spec = resolved.spec
        let visible = resolved.visible
        Group {
            if let spec {
                ZStack(alignment: .top) {
                    TopSafeAreaGlass(topInset: topChrome.top)
                    renderedBar(spec)
                        .environment(\.ripulRailGutters, spec.usesRailGutters)
                        .topChromeExclusion(topChrome)
                        .padding(.top, topChrome.top)
                }
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
            }
        }
        .ignoresSafeArea(edges: .top)
        .ignoresSafeArea(.keyboard)
    }

    static func resolvedGlassSpacing(for spec: RipulShellTopBarSpec) -> CGFloat {
        (spec.actionIcon != nil || spec.hasTrailingAccessory) ? 8 : 0
    }

    @ViewBuilder
    private func renderedBar(_ spec: RipulShellTopBarSpec) -> some View {
        let edgesInRail = host.hostsEdgeControlsInRail(route: host.activeRoute, spec: spec)
        GlassTopBar(
            title: spec.title,
            subtitle: spec.subtitle,
            scope: spec.scope,
            leadingIcon: spec.leadingIcon,
            showLeading: edgesInRail ? false : spec.showLeading,
            leadingIdentifier: spec.leadingIdentifier,
            leadingAccessibilityLabel: spec.leadingAccessibilityLabel,
            screenKey: spec.screenKey,
            screenTip: spec.closures.screenTip,
            onLeading: edgesInRail ? nil : spec.closures.onLeading,
            actionIcon: edgesInRail ? nil : spec.actionIcon,
            onAction: edgesInRail ? nil : spec.closures.onAction,
            actionLabel: edgesInRail ? nil : spec.actionLabel,
            center: spec.hasCustomCenter ? { spec.closures.customCenter?() ?? AnyView(EmptyView()) } : nil,
            centerInPill: spec.centerInPill,
            centerOwnsGlass: false,
            centerOwnsPadding: spec.centerOwnsPadding,
            centerExpanded: spec.centerExpanded,
            centerIdentifier: spec.centerIdentifier,
            glassSpacing: edgesInRail ? 0 : Self.resolvedGlassSpacing(for: spec),
            trailingAccessory: spec.hasTrailingAccessory ? spec.closures.trailingAccessory : nil,
            trailingOuter: spec.hasTrailingOuter ? spec.closures.trailingOuter : nil,
            onMenuOpen: edgesInRail ? nil : spec.closures.onMenuOpen,
            centerInset: edgesInRail ? 0 : spec.centerInset,
            switcherEnabled: spec.switcherEnabled,
            showsMenu: edgesInRail ? false : spec.showsMenu,
            onDoubleTapTitle: spec.closures.onDoubleTapTitle,
            onTapTitle: spec.closures.onTapTitle,
            menuKey: spec.menuKey.map { "\(host.activeRoute)|\($0)" }
        ) {
            spec.closures.menu()
        }
        .popovers(
            title: spec.closures.titlePopover,
            action: edgesInRail ? nil : spec.closures.actionPopover
        )
        // Explicitly prevent the overlay's own GlassTopBar from trying to
        // publish back into the host it is rendering for.
        .environment(\.ripulShellTopBar, nil)
        .environment(\.ripulShellTopBarRoute, nil)
    }
}
#endif

// MARK: - Eligibility probe (excludes modal sheets and detects pushed NavigationStack details)

#if os(iOS) && !targetEnvironment(macCatalyst)
/// Child `UIViewController` probe that inspects UIKit's containment and
/// navigation hierarchy to determine whether a `GlassTopBar` lives inside an
/// eligible tab root vs a modal sheet / popover (must render locally), and
/// whether a `NavigationStack` detail has been pushed on top of it.
///
/// Using `UIViewControllerRepresentable` delivers standard UIKit containment
/// callbacks (`didMove(toParent:)`, `viewWillAppear`, `viewWillDisappear`,
/// `viewDidAppear`, `viewDidDisappear`) on the first frame of every push, pop,
/// and cancelled interactive swipe-back without touching `UINavigationController.delegate`.
struct ShellTopBarEligibilityProbe: UIViewControllerRepresentable {
    let onUpdate: (_ isModalSheet: Bool, _ pushedDetail: Bool, _ becameActive: Bool) -> Void

    func makeUIViewController(context: Context) -> ProbeViewController {
        let vc = ProbeViewController()
        vc.onUpdate = onUpdate
        return vc
    }

    func updateUIViewController(_ vc: ProbeViewController, context: Context) {
        vc.onUpdate = onUpdate
        // Lifecycle callbacks (`didMove`, `viewWillAppear`, `viewDidAppear`,
        // `viewWillDisappear`, `viewDidDisappear`) already cover containment and
        // push/pop transitions; avoid scheduling a hierarchy walk on every body pass.
        if !vc.hasEvaluated {
            vc.scheduleCheck(becameActive: false)
        }
    }

    final class ProbeViewController: UIViewController {
        var onUpdate: ((Bool, Bool, Bool) -> Void)?
        private var lastResult: (Bool, Bool)?
        var hasEvaluated: Bool { lastResult != nil }
        private var scheduled = false
        private var pendingBecameActive = false

        override func loadView() {
            let v = UIView()
            v.isUserInteractionEnabled = false
            v.backgroundColor = .clear
            self.view = v
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                scheduleCheck(becameActive: false)
            }
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            scheduleCheck(becameActive: true)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            scheduleCheck(becameActive: true)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            scheduleCheck(becameActive: false)
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            scheduleCheck(becameActive: false)
        }

        func scheduleCheck(becameActive: Bool) {
            if becameActive { pendingBecameActive = true }
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                let active = self.pendingBecameActive
                self.pendingBecameActive = false
                self.evaluate(becameActive: active)
            }
        }

        func evaluate(becameActive: Bool) {
            guard parent != nil else { return }

            // Walk to the root of this presentation to detect modal sheets /
            // popovers. `.overCurrentContext` is allowed because `ChatOwnLayer`
            // presents the Agent tab's cover that way under `oneBar`.
            var root: UIViewController = self
            while let p = root.parent { root = p }
            let isModalSheet: Bool
            if root.presentingViewController != nil {
                isModalSheet = root.modalPresentationStyle != .overCurrentContext
            } else {
                isModalSheet = false
            }

            // Detect a child pushed onto an enclosing UINavigationController.
            let pushedDetail: Bool
            if let nav = navigationController,
               nav.viewControllers.count > 1,
               let top = nav.topViewController {
                pushedDetail = !Self.isSameOrDescendant(self, of: top)
            } else {
                pushedDetail = false
            }

            let next = (isModalSheet, pushedDetail)
            let stateChanged = lastResult == nil || lastResult! != next
            lastResult = next
            if stateChanged || (becameActive && !isModalSheet && !pushedDetail) {
                onUpdate?(isModalSheet, pushedDetail, becameActive)
            }
        }

        private static func isSameOrDescendant(_ vc: UIViewController, of ancestor: UIViewController) -> Bool {
            var current: UIViewController? = vc
            while let candidate = current {
                if candidate === ancestor { return true }
                current = candidate.parent
            }
            return false
        }
    }
}
#endif
