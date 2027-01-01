import SwiftUI

/// Search text field with magnifying glass icon, clear button, and
/// material background.
public struct GlassSearchField: View {
    let placeholder: String
    @Binding var text: String
    var minHeight: CGFloat? = nil
    @FocusState private var isFocused: Bool

    /// Trailing clear hit-zone width inside the search pill. Keeping the text
    /// field clear of this strip lets a tap anywhere along the trailing edge of
    /// the search bar clear the query without hitting `UITextField`, while
    /// keeping the `xmark.circle.fill` icon visually inset 10pt from the edge.
    #if os(iOS)
    static let clearTapWidth: CGFloat = 44
    /// Minimum vertical hit-target height for the clear button (Apple HIG 44pt),
    /// centered over the 34pt pill so slightly high or low edge taps still clear.
    static let clearTapMinHeight: CGFloat = 44
    /// Trailing cushion past the pill's outer edge (safe against the 8pt gap to
    /// adjacent filter/action controls).
    static let clearTapTrailingOverflow: CGFloat = 4
    #else
    static let clearTapWidth: CGFloat = 36
    static let clearTapMinHeight: CGFloat = 0
    static let clearTapTrailingOverflow: CGFloat = 0
    #endif

    public init(_ placeholder: String = "Search", text: Binding<String>, minHeight: CGFloat? = nil) {
        self.placeholder = placeholder
        self._text = text
        self.minHeight = minHeight
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.ripulIcon(.caption))
                .foregroundStyle(.ripul(.textSecondary))
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.ripul(.subheadline))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .focused($isFocused)
                .frame(minHeight: 22)
        }
        // Hold the row at 22pt minimum so UIKitTextField attaching UIFieldEditor
        // on first focus (which recalculates intrinsic height for the custom
        // theme font from 22pt to 15-18pt) never shrinks the search pill vertically.
        .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
        .padding(.leading, 10)
        .padding(.trailing, text.isEmpty ? 10 : 0)
        .padding(.vertical, minHeight != nil ? 4 : 6)
        .frame(minHeight: minHeight)
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
        .padding(.trailing, text.isEmpty ? 0 : Self.clearTapWidth)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 10))
        .overlay(alignment: .trailing) {
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.trailing, 10 + Self.clearTapTrailingOverflow)
                        .frame(width: Self.clearTapWidth + Self.clearTapTrailingOverflow, alignment: .trailing)
                        .frame(minHeight: Self.clearTapMinHeight, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear search")
                .uiKitIdentifier("GlassSearchField.clearButton")
                .buttonStyle(.plain)
                .padding(.trailing, -Self.clearTapTrailingOverflow)
            }
        }
        #if os(iOS)
        .background(SearchFieldTapAwayInstaller(isFocused: $isFocused, hasClearButton: !text.isEmpty))
        #endif
    }
}

#if os(iOS)
/// Window-level tap observer scoped to a single `GlassSearchField`. While this
/// search field is focused, a tap anywhere outside its pill ends editing and
/// lowers the keyboard without swallowing or delaying the touch.
private struct SearchFieldTapAwayInstaller: UIViewRepresentable {
    @FocusState.Binding var isFocused: Bool
    let hasClearButton: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> InstallerView {
        let view = InstallerView()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        context.coordinator.installerView = view
        return view
    }

    func updateUIView(_ uiView: InstallerView, context: Context) {
        context.coordinator.installerView = uiView
        context.coordinator.isFocused = isFocused
        context.coordinator.hasClearButton = hasClearButton
        let unfocus: () -> Void = { isFocused = false }
        context.coordinator.onDismiss = unfocus
    }

    static func dismantleUIView(_ uiView: InstallerView, coordinator: Coordinator) {
        coordinator.attach(to: nil)
    }

    final class InstallerView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            coordinator?.attach(to: window)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var installerView: InstallerView?
        private weak var window: UIWindow?
        var isFocused: Bool = false
        var hasClearButton: Bool = false
        var onDismiss: (() -> Void)?
        /// The text field in this pill that UIKit says is editing, for when `isFocused`
        /// lags behind it. Found by walking the window for the first responder instead,
        /// every touch anywhere in the app searched about a thousand views first, in the
        /// frame it landed in (a 32 ms frame mid-fling, iPhone 17 Pro Max, 14 November 2026).
        private weak var editingField: UITextField?

        override init() {
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(editingBegan(_:)),
                                                   name: UITextField.textDidBeginEditingNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(editingEnded(_:)),
                                                   name: UITextField.textDidEndEditingNotification, object: nil)
        }

        @objc private func editingBegan(_ note: Notification) {
            guard let field = note.object as? UITextField, let installerView,
                  field.window != nil, field.window === installerView.window else { return }
            let center = field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: installerView)
            if installerView.bounds.insetBy(dx: -8, dy: -8).contains(center) { editingField = field }
        }

        @objc private func editingEnded(_ note: Notification) {
            if let field = note.object as? UITextField, field === editingField { editingField = nil }
        }

        private lazy var recognizer: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.cancelsTouchesInView = false
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            return tap
        }()

        func attach(to window: UIWindow?) {
            guard window !== self.window else { return }
            self.window?.removeGestureRecognizer(recognizer)
            self.window = window
            window?.addGestureRecognizer(recognizer)
        }

        @objc private func tapped() {
            onDismiss?()
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            window?.endEditing(true)
        }

        private func isOwnTextFieldEditing() -> Bool {
            isFocused || editingField?.isFirstResponder == true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard isOwnTextFieldEditing(), let installerView else { return false }
            // Taps inside the search pill itself (text field, clear button, icon)
            // are for interacting with the search field, not leaving it.
            let point = touch.location(in: installerView)
            if installerView.bounds.contains(point) { return false }
            if hasClearButton {
                let extraY = max(0, (GlassSearchField.clearTapMinHeight - installerView.bounds.height) / 2)
                let width = GlassSearchField.clearTapWidth + GlassSearchField.clearTapTrailingOverflow
                let isRTL = installerView.effectiveUserInterfaceLayoutDirection == .rightToLeft
                let minX = isRTL
                    ? installerView.bounds.minX - GlassSearchField.clearTapTrailingOverflow
                    : installerView.bounds.maxX - GlassSearchField.clearTapWidth
                let clearHitRect = CGRect(
                    x: minX,
                    y: installerView.bounds.minY - extraY,
                    width: width,
                    height: installerView.bounds.height + extraY * 2
                )
                if clearHitRect.contains(point) { return false }
            }
            // Taps into another text input let UIKit move first responder directly.
            var view = touch.view
            while let current = view {
                if current is UITextField || current is UITextView { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
#endif

/// Small pill button for toggling selection mode. Collapses to an icon-only
/// circular glass button under horizontal width pressure (`iconOnly: true`).
public struct GlassSelectButton: View {
    let isSelecting: Bool
    var height: CGFloat? = nil
    var iconOnly: Bool = false
    let action: () -> Void

    public init(
        isSelecting: Bool,
        height: CGFloat? = nil,
        iconOnly: Bool = false,
        action: @escaping () -> Void
    ) {
        self.isSelecting = isSelecting
        self.height = height
        self.iconOnly = iconOnly
        self.action = action
    }

    public var body: some View {
        let matched = height != nil
        let label = isSelecting ? "Cancel" : "Select"
        let iconName = isSelecting ? "xmark" : "checkmark.circle"
        Button(action: action) {
            if iconOnly {
                let side = height ?? 28
                Image(systemName: iconName)
                    .font(.ripulIcon(matched ? .footnote : .caption2, weight: .semibold))
                    .frame(width: side, height: side)
                    .modifier(GlassCapsuleBackground())
                    .contentShape(Capsule())
            } else {
                HStack(spacing: matched ? 5 : 4) {
                    Image(systemName: iconName)
                        .font(.ripulIcon(matched ? .footnote : .caption2, weight: .semibold))
                        .ripulEvenIcon()
                    Text(label).ripulText()
                        .font(.ripul(matched ? .footnote : .caption, weight: .medium))
                        .lineLimit(1)
                }
                .textCase(nil)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, matched ? 12 : 8)
                .padding(.vertical, matched ? 0 : 4)
                .frame(height: height)
                .modifier(GlassCapsuleBackground())
                .contentShape(Capsule())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// How a panel that is glass by default is drawn. Offered in the app's UX Settings and
/// kept in the standard defaults. Under a theme that names no `surface`, which is every
/// app that has not chosen one, `.automatic` is the clear glass every panel drew before
/// the choice existed.
public enum GlassPanelStyle: String, CaseIterable, Identifiable, Sendable {
    /// Tinted glass in dark mode and clear glass in light, where the theme names a
    /// `surface` to tint with; clear glass otherwise. Measured under paper and navy:
    /// clear glass lifts a dark panel's ground and costs a title a third of its contrast
    /// (10.0 to 1 against 15.0), and costs nothing in light.
    case automatic
    /// Clear glass: the ground shows through, lifted by the glass.
    case glass
    /// Glass carrying the theme's `surface`, so text stands on the card's own colour.
    case tintedGlass
    /// The theme's `surface` with no glass, as a grouped list's rows are drawn.
    case solid

    public static let defaultsKey = "ripul.panelStyle"
    /// A glass panel draws its glass around its content, as before 16 November 2026, instead
    /// of as a layer behind it (`GlassPanelBackground.glass`). Off: behind is the default
    /// (Peter, 16 November 2026). `ripul://perf?panelGlassBehind=off` sets it. A key of its
    /// own, so a value stored under the first switch's key (`ripul.panelGlassBehind`, off by
    /// default) does not hold a phone on the old drawing.
    public static let glassAroundKey = "ripul.panelGlassAround"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: "Automatic"
        case .glass: "Glass"
        case .tintedGlass: "Tinted Glass"
        case .solid: "Solid Card"
        }
    }

    /// How much of the theme's `surface` a tinted panel carries.
    static let tintOpacity = 0.85

    /// The style to draw: this one, or what `.automatic` stands for now.
    func resolved(dark: Bool) -> GlassPanelStyle {
        guard self == .automatic else { return self }
        return dark && !RipulTheme.isDefault(.surface) ? .tintedGlass : .glass
    }
}

public struct GlassPanelBackground: ViewModifier {
    var followsContainerTopCorners: Bool
    var followsContainerBottomCorners: Bool
    @StoredDefault(GlassPanelStyle.defaultsKey) private var chosen = GlassPanelStyle.automatic
    @StoredDefault(GlassPanelStyle.glassAroundKey) private var glassAround = false
    @Environment(\.glassPanelMayDrawBehind) private var mayDrawBehind
    /// Only where a panel asks for it (`glassPanelMayDrawBehind`): the session list. Every
    /// other panel keeps its glass around its content. Behind, the drawer's machine panels
    /// (clipped, then faded while offline) drew their names doubled and blurred under the
    /// glass (the glass agent's sweep on the 15 Pro Max, 17 November 2026).
    private var glassBehind: Bool { mayDrawBehind && !glassAround }
    @Environment(\.colorScheme) private var colorScheme

    public init(followsContainerTopCorners: Bool = false, followsContainerBottomCorners: Bool = false) {
        self.followsContainerTopCorners = followsContainerTopCorners
        self.followsContainerBottomCorners = followsContainerBottomCorners
    }
    public func body(content: Content) -> some View {
        let style = chosen.resolved(dark: colorScheme == .dark)
        #if os(iOS)
        if #available(iOS 26.0, *) {
            if (followsContainerTopCorners || followsContainerBottomCorners), SessionsPanelLayout.hasConcentricShapes {
                // Only edge-touching panels follow the display. Corners away
                // from a display edge (split columns, sheets, side rail) retain
                // a 16pt minimum instead of squaring off.
                // AnyView, so this body's type doesn't name ConcentricRectangle:
                // SwiftUI resolves a body's whole type whichever branch runs,
                // and on a 26.0 beta that type is missing (see hasConcentricShapes).
                let shape = SessionsPanelLayout.shape(
                    followsTopCorners: followsContainerTopCorners,
                    followsBottomCorners: followsContainerBottomCorners
                )
                switch style {
                case .glass, .automatic:
                    AnyView(Self.glass(.clear, in: shape, around: content.clipShape(shape), behind: glassBehind))
                case .tintedGlass:
                    AnyView(Self.glass(.clear.tint(Self.tint), in: shape, around: content.clipShape(shape), behind: glassBehind))
                case .solid:
                    AnyView(content.clipShape(shape).background { shape.fill(Self.card) })
                }
            } else {
                switch style {
                case .glass, .automatic:
                    Self.glass(.clear, in: .rect(cornerRadius: 16), around: content, behind: glassBehind)
                case .tintedGlass:
                    Self.glass(.clear.tint(Self.tint), in: .rect(cornerRadius: 16), around: content, behind: glassBehind)
                case .solid:
                    content.background(Self.card, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        } else {
            switch style {
            case .glass, .automatic:
                content
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            case .tintedGlass:
                content
                    .background(Self.tint, in: RoundedRectangle(cornerRadius: 16))
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            case .solid:
                content
                    .background(Self.card, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        #else
        if #available(macOS 26.0, *) {
            switch style {
            case .glass, .automatic:
                content
                    .background(.clear)
                    .ripulGlassEffect(.clear, in: .rect(cornerRadius: 16), site: "panel")
            case .tintedGlass:
                content
                    .background(.clear)
                    .ripulGlassEffect(.clear.tint(Self.tint), in: .rect(cornerRadius: 16), site: "panel")
            case .solid:
                content
                    .background(Self.card, in: RoundedRectangle(cornerRadius: 16))
            }
        } else {
            switch style {
            case .glass, .automatic:
                content
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            case .tintedGlass:
                content
                    .background(Self.tint, in: RoundedRectangle(cornerRadius: 16))
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            case .solid:
                content
                    .background(Self.card, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        #endif
    }

    /// The panel's glass as a layer of its own behind its content, or, with
    /// `GlassPanelStyle.glassAroundKey` on, around the content as it was drawn until
    /// 16 November 2026. The session list scrolls inside this panel. Around, glass gave
    /// every row's separator and icon badge a vibrant pass of its own each frame (83
    /// offscreen passes on screen against 57), and on the 15 Pro Max a block of flicks had
    /// 77 late frames on average against 40.5 behind (8 interleaved blocks). Behind, those
    /// draw in plain colours, so the panel tells its content (`onGlassPanelBehind`), and the
    /// list's separators take the colour glass gave them (`rowSeparator`).
    @available(iOS 26.0, macOS 26.0, *)
    @ViewBuilder
    private static func glass<V: View, S: Shape>(_ glass: Glass, in shape: S, around content: V, behind: Bool) -> some View {
        if behind {
            content
                .environment(\.onGlassPanelBehind, true)
                .background { Color.clear.ripulGlassEffect(glass, in: shape, site: "panel") } // theme-mapping: a clear carrier for the panel's glass, drawing nothing of its own
        } else {
            content.ripulGlassEffect(glass, in: shape, site: "panel")
        }
    }

    /// The card a solid panel stands on, and the colour a tinted one carries.
    private static var card: Color { Color.ripul(.surface) } // theme-mapping: new with the panel styles; a glass panel draws no colour of its own
    private static var tint: Color { card.opacity(GlassPanelStyle.tintOpacity) }
}

public struct GlassCapsuleBackground: ViewModifier {
    public init() {}
    public func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content.ripulGlassEffect(.clear.interactive(), in: .capsule, site: "panel")
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
        }
        #else
        if #available(macOS 26.0, *) {
            content
                .background(.clear)
                .ripulGlassEffect(.clear.interactive(), in: .capsule, site: "panel")
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
        }
        #endif
    }
}

private struct OnGlassPanelBehindKey: EnvironmentKey {
    static let defaultValue = false
}

private struct GlassPanelMayDrawBehindKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Glass panels in here may draw their glass behind their content
    /// (`GlassPanelBackground`). Set only on the session list's panel, where it was measured
    /// and checked; off everywhere else.
    package var glassPanelMayDrawBehind: Bool {
        get { self[GlassPanelMayDrawBehindKey.self] }
        set { self[GlassPanelMayDrawBehindKey.self] = newValue }
    }

    /// This view sits in a glass panel that draws its glass behind its content
    /// (`GlassPanelBackground`), so a colour glass used to treat for it is drawn plain and
    /// takes the colour glass gave it instead (`RipulColorRole.rowSeparator`).
    var onGlassPanelBehind: Bool {
        get { self[OnGlassPanelBehindKey.self] }
        set { self[OnGlassPanelBehindKey.self] = newValue }
    }
}

extension RipulColorRole {
    /// A list's row separators in a panel whose glass is behind it: the system separator in
    /// light, as glass drew it, and in dark the lighter #40414F glass made of it over the
    /// shipped theme's panel (measured on the 17 Pro Max; plain, the list drew #383943).
    static let rowSeparator = RipulColorRole("rowSeparator", default: "system:separator", dark: "#40414F",
                                             label: "Row separator")
}
