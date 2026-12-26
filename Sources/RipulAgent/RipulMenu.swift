import SwiftUI

/// Opens a menu's content where a pointer the app draws itself clicked: the cursor on the
/// monitor an iPhone draws on, or another phone driving this phone's screen (the app's
/// MonitorDeskMode.swift). The app sets one on the screens a pointer drives; elsewhere there is
/// none. A class, and one instance, so setting it again changes nothing SwiftUI compares.
public final class RipulPointerMenuPresenter {
    private let present: (AnyView, CGRect?) -> Void
    private let showAlert: (AnyView?, AnyHashable, (() -> Void)?) -> Void
    /// Menus open here. Else they are the system's.
    let opensMenus: Bool
    #if os(iOS)
    /// A phone that is a view in an app (`RipulPhoneLayer`): its alerts are drawn on it.
    private(set) weak var phone: RipulPhoneLayer?
    private(set) var outer: RipulPointerMenuPresenter?

    /// `outer` is whoever has the pointer over the app that phone is in, if anybody does.
    init(phone: RipulPhoneLayer, outer: RipulPointerMenuPresenter?) {
        (self.phone, self.outer, opensMenus) = (phone, outer, outer?.opensMenus ?? false)
        present = { outer?.present($0, $1) }
        showAlert = { _, _, _ in }
    }
    #endif

    public init(_ present: @escaping (AnyView, CGRect?) -> Void,
                alert: @escaping (AnyView?, AnyHashable, (() -> Void)?) -> Void = { _, _, _ in }) {
        self.present = present
        self.showAlert = alert
        opensMenus = true
    }

    /// Shows `content`, a menu's items, in the pointer's own menu: under `anchor` (the frame of the
    /// button that opens it, in its window's coordinates) as the system opens a button's menu, or at
    /// the pointer when there is none.
    public func callAsFunction(_ content: AnyView, from anchor: CGRect? = nil) {
        present(content, anchor)
    }

    /// Shows `content`, an alert's panel (`ripulAlert`), over the screen the pointer drives, or
    /// takes away the one `id` showed (nil). `dismiss` closes it as its buttons do: a click that
    /// presses one runs only the button's own action (accessibility activation), so the pointer
    /// closes the panel after it.
    public func alert(_ content: AnyView?, id: AnyHashable, dismiss: (() -> Void)? = nil) {
        showAlert(content, id, dismiss)
    }
}

private struct RipulPointerMenuPresenterKey: EnvironmentKey {
    static let defaultValue: RipulPointerMenuPresenter? = nil
}

public extension EnvironmentValues {
    /// Set on the screens a pointer the app draws itself drives: where a `RipulMenu` opens.
    var ripulPointerMenuPresenter: RipulPointerMenuPresenter? {
        get { self[RipulPointerMenuPresenterKey.self] }
        set { self[RipulPointerMenuPresenterKey.self] = newValue }
    }
}

/// A `Menu` that a pointer the app draws itself can open as well as a finger.
///
/// SwiftUI fills a menu only as it opens, and no public call opens one, so a click from the
/// monitor's cursor found an empty menu (Peter's Duo, 19 November 2026). Where a pointer drives
/// the screen (`ripulPointerMenuPresenter`), this is a plain button, which a click presses, and
/// its content opens in the pointer's own menu, built only then. Everywhere else it is the
/// system's menu, as before. Its initialisers are `Menu`'s, so a call site changes only its name.
public struct RipulMenu<Content: View, Label: View>: View {
    @Environment(\.ripulPointerMenuPresenter) private var presenter
    @Environment(\.ripulInPointerMenu) private var inPointerMenu
    /// Where the button is, so its menu opens under it. Kept out of SwiftUI's state: a menu in a
    /// scrolling list moves with every frame, and nothing is drawn from it.
    @State private var anchor = RipulPointerMenuAnchor()
    private let content: () -> Content
    private let label: () -> Label

    public init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder label: @escaping () -> Label) {
        self.content = content
        self.label = label
    }

    public var body: some View {
        if let presenter, presenter.opensMenus {
            Button {
                presenter(AnyView(content()), from: anchor.frame)
            } label: {
                if inPointerMenu {
                    // A submenu in the pointer's menu, marked as the system marks one.
                    HStack(spacing: 0) {
                        label()
                        Spacer(minLength: 16)
                        Image(systemName: "chevron.right")
                            .font(.ripul(.footnote, weight: .semibold))
                            .foregroundStyle(.ripul(.textSecondary))
                            .accessibilityHidden(true)
                    }
                } else {
                    label()
                }
            }
            .modifier(RipulPointerMenuAnchorReader(anchor: anchor))
        } else {
            Menu(content: content, label: label)
        }
    }
}

/// The frame a pointer's menu opens under, in its window's coordinates.
final class RipulPointerMenuAnchor {
    var frame: CGRect?
}

struct RipulPointerMenuAnchorReader: ViewModifier {
    let anchor: RipulPointerMenuAnchor

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { anchor.frame = $0 }
    }
}

public extension RipulMenu where Label == Text {
    init(_ titleKey: LocalizedStringKey, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Text(titleKey) }
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Text(title) }
    }
}
