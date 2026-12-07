import SwiftUI

// MARK: - List Style Policy (Single Source of Truth)
//
// Call sites declare semantic intent (`RipulListRole`: standard browseable list,
// log stream, or custom-chrome rows) instead of hardcoding SwiftUI `.listStyle(...)`.
// Changing `RipulListStylePolicy.default.standard` (or injecting `.ripulListStylePolicy(...)`
// at the root) switches every standard list across the app in one place.

/// Platform-independent visual presentation for a `List` or `Form`.
public enum RipulListStyle: String, CaseIterable, Hashable, Sendable {
    /// Rounded inset section cards floating over `surfaceSunken`.
    case insetPanels
    /// Edge-to-edge rows without outer section card chrome.
    case plain
    /// Full-width grouped sections without horizontal card insets.
    case grouped
    /// Platform sidebar presentation.
    case sidebar
}

/// Semantic list role declared at call sites instead of a concrete SwiftUI style.
public enum RipulListRole: Hashable, Sendable {
    /// Standard browseable/sectioned screens (Files, Repos, Devices, Settings, etc.).
    case standard
    /// Monospace streaming log output needing full line width.
    case logStream
    /// Lists whose rows draw their own inset panels (e.g. Sessions `GlassRichList`).
    case customChrome
    /// Leaves any existing list style untouched (used by the redirect plug-in).
    case automatic
}

/// Central policy mapping semantic list roles to visual list styles.
public struct RipulListStylePolicy: Hashable, Sendable {
    public var standard: RipulListStyle
    public var logStream: RipulListStyle
    public var customChrome: RipulListStyle

    public init(
        standard: RipulListStyle = .insetPanels,
        logStream: RipulListStyle = .plain,
        customChrome: RipulListStyle = .plain
    ) {
        self.standard = standard
        self.logStream = logStream
        self.customChrome = customChrome
    }

    public func style(for role: RipulListRole) -> RipulListStyle? {
        switch role {
        case .standard: return standard
        case .logStream: return logStream
        case .customChrome: return customChrome
        case .automatic: return nil
        }
    }

    public static let `default` = RipulListStylePolicy()
}

private struct RipulListStylePolicyKey: EnvironmentKey {
    static let defaultValue = RipulListStylePolicy.default
}

extension EnvironmentValues {
    public var ripulListStylePolicy: RipulListStylePolicy {
        get { self[RipulListStylePolicyKey.self] }
        set { self[RipulListStylePolicyKey.self] = newValue }
    }
}

extension View {
    /// Override the `RipulListStylePolicy` for lists inside this view hierarchy.
    public func ripulListStylePolicy(_ policy: RipulListStylePolicy) -> some View {
        environment(\.ripulListStylePolicy, policy)
    }
}

// MARK: - Lists
//
// A grouped list draws its own ground, its rows' cards and its separators in the system's
// colours, and no root reaches them (docs/theming-for-hosts.md, "Lists"). These carry the
// theme's `surfaceSunken`, `surface` and `separator` to a list, plus the policy-resolved
// list style for its `RipulListRole`.

extension View {
    /// On a `List` or a `Form`: applies the `RipulListStylePolicy` style for `role`
    /// (default `.standard`), the theme's `surfaceSunken` ground (or hidden ground for
    /// `.customChrome`), and pairs with `.ripulThemedListRows()` for `surface` & `separator`.
    public func ripulThemedList(_ role: RipulListRole = .standard) -> some View {
        modifier(RipulThemedListGround(role: role))
    }

    /// On the content of a list, a section or a row: the rows' background in the theme's
    /// `surface` and their separators in `separator`. `ripulThemedList()` cannot reach
    /// the rows from outside the list, so a list themed by a modifier needs this inside.
    public func ripulThemedListRows() -> some View { modifier(RipulThemedListRows()) }
}

private struct RipulListStyleModifier: ViewModifier {
    let style: RipulListStyle

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        switch style {
        case .insetPanels:
            content.listStyle(.insetGrouped)
        case .plain:
            content.listStyle(.plain)
        case .grouped:
            content.listStyle(.grouped)
        case .sidebar:
            content.listStyle(.sidebar)
        }
        #else
        switch style {
        case .insetPanels, .grouped:
            content.listStyle(.inset)
        case .plain:
            content.listStyle(.plain)
        case .sidebar:
            content.listStyle(.sidebar)
        }
        #endif
    }
}

private struct RipulThemedListGround: ViewModifier {
    let role: RipulListRole
    @Environment(\.ripulListStylePolicy) private var policy

    @ViewBuilder
    func body(content: Content) -> some View {
        styled(content)
    }

    @ViewBuilder
    private func styled(_ content: Content) -> some View {
        if let style = policy.style(for: role) {
            grounded(content.modifier(RipulListStyleModifier(style: style)))
        } else {
            grounded(content)
        }
    }

    @ViewBuilder
    private func grounded<V: View>(_ view: V) -> some View {
        if role == .customChrome {
            view.scrollContentBackground(.hidden)
        } else if RipulTheme.isDefault(.surfaceSunken) {
            // Untouched until a theme names the ground: not even the system's own values are
            // set, so a list that sets its own keeps them.
            view
        } else {
            view
                .scrollContentBackground(.hidden)
                .background { Color.ripul(.surfaceSunken).ignoresSafeArea() }
        }
    }
}

private struct RipulThemedListRows: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        let surface = !RipulTheme.isDefault(.surface)
        let separator = !RipulTheme.isDefault(.separator)
        if !surface && !separator {
            content
        } else {
            content
                .listRowBackground(surface ? Color.ripul(.surface) : nil)
                .listRowSeparatorTint(separator ? Color.ripul(.separator) : nil)
                .listSectionSeparatorTint(separator ? Color.ripul(.separator) : nil)
        }
    }
}

// MARK: Text with no colour of its own, in source that was migrated

extension View {
    /// On a `Text` that has no colour of its own: the theme's `text` colour once a theme
    /// names one. Until then the text is left exactly as it is, so a text that takes its
    /// colour from a view round it, in this file or another, still does.
    /// `ripul-theme migrate --text` writes it; the redirect plug-in does the same with no line.
    public func ripulText() -> some View { modifier(RipulBareText()) }
}

private struct RipulBareText: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if RipulTheme.isDefault(.text) {
            content
        } else {
            content.foregroundStyle(.ripul(.text))
        }
    }
}

// MARK: Lists in source nobody edited
//
// What the redirect plug-in's generated `List`, `Form` and `Section` put round the host's
// own (tools/redirect/RipulThemeRedirect.swift.txt).

extension RipulThemeRedirect {
    /// Round a host's `List` or `Form`. Keeps its own style via `.automatic`.
    public static func list<Content: View>(_ list: Content) -> some View { list.ripulThemedList(.automatic) }

    /// Round the content of a host's `List`, `Form` or `Section`.
    public static func rows<Content: View>(_ content: Content) -> some View { content.ripulThemedListRows() }

    /// Round the header of a host's `Section`.
    public static func sectionHeader<Content: View>(_ header: Content) -> some View { header.ripulSectionHeader() }

    /// Round the footer of a host's `Section`.
    public static func sectionFooter<Content: View>(_ footer: Content) -> some View { footer.ripulSectionFooter() }
}
