import SwiftUI

// `ripulAlert` and `ripulConfirmationDialog`: SwiftUI's `alert` and `confirmationDialog`, with
// the same arguments, that a pointer the app draws itself can answer as well as a finger.
//
// A system alert's buttons can be pressed from code only through private parts of UIKit, so on
// the monitor an iPhone draws on an alert could not be answered in a store build (Peter, 19
// November 2026). Where a pointer drives the screen (`ripulPointerMenuPresenter`), these show the
// same title, message and buttons in a panel of SwiftUI's own buttons, which a click presses; a
// button closes it, as an alert's does. Everywhere else they are the system's, as before.

private struct RipulAlertTintKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

public extension EnvironmentValues {
    /// The colour of an alert's buttons, and of a dialog's, where it isn't the page's tint. A site's pages ask in the system's own ink, as any
    /// other app's alerts do, and a button that deletes is red in either.
    var ripulAlertTint: Color? {
        get { self[RipulAlertTintKey.self] }
        set { self[RipulAlertTintKey.self] = newValue }
    }
}

/// What is put up over a page takes the tint of the view it hangs on.
private struct RipulAlertTint: ViewModifier {
    let tint: Color?

    func body(content: Content) -> some View {
        if let tint { content.tint(tint) } else { content }
    }
}

private enum RipulAlertKind {
    case alert
    case dialog(Visibility)

    var isDialog: Bool { if case .dialog = self { true } else { false } }
}

public extension View {
    // MARK: Alerts

    func ripulAlert<A: View>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>,
                             @ViewBuilder actions: () -> A) -> some View {
        modifier(RipulAlertModifier<A, EmptyView>(kind: .alert, title: Text(titleKey), isPresented: isPresented,
                                                  actions: actions(), message: nil))
    }

    @_disfavoredOverload
    func ripulAlert<S: StringProtocol, A: View>(_ title: S, isPresented: Binding<Bool>,
                                                @ViewBuilder actions: () -> A) -> some View {
        modifier(RipulAlertModifier<A, EmptyView>(kind: .alert, title: Text(title), isPresented: isPresented,
                                                  actions: actions(), message: nil))
    }

    func ripulAlert<A: View>(_ title: Text, isPresented: Binding<Bool>,
                             @ViewBuilder actions: () -> A) -> some View {
        modifier(RipulAlertModifier<A, EmptyView>(kind: .alert, title: title, isPresented: isPresented,
                                                  actions: actions(), message: nil))
    }

    func ripulAlert<A: View, M: View>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>,
                                      @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View {
        modifier(RipulAlertModifier(kind: .alert, title: Text(titleKey), isPresented: isPresented,
                                    actions: actions(), message: message()))
    }

    @_disfavoredOverload
    func ripulAlert<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>,
                                                         @ViewBuilder actions: () -> A,
                                                         @ViewBuilder message: () -> M) -> some View {
        modifier(RipulAlertModifier(kind: .alert, title: Text(title), isPresented: isPresented,
                                    actions: actions(), message: message()))
    }

    func ripulAlert<A: View, M: View>(_ title: Text, isPresented: Binding<Bool>,
                                      @ViewBuilder actions: () -> A, @ViewBuilder message: () -> M) -> some View {
        modifier(RipulAlertModifier(kind: .alert, title: title, isPresented: isPresented,
                                    actions: actions(), message: message()))
    }

    func ripulAlert<A: View, T>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?,
                                @ViewBuilder actions: @escaping (T) -> A) -> some View {
        modifier(RipulAlertPresentingModifier<A, EmptyView, T>(kind: .alert, title: Text(titleKey),
                                                               isPresented: isPresented, data: data,
                                                               actions: actions, message: nil))
    }

    @_disfavoredOverload
    func ripulAlert<S: StringProtocol, A: View, T>(_ title: S, isPresented: Binding<Bool>, presenting data: T?,
                                                   @ViewBuilder actions: @escaping (T) -> A) -> some View {
        modifier(RipulAlertPresentingModifier<A, EmptyView, T>(kind: .alert, title: Text(title),
                                                               isPresented: isPresented, data: data,
                                                               actions: actions, message: nil))
    }

    func ripulAlert<A: View, M: View, T>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>,
                                         presenting data: T?, @ViewBuilder actions: @escaping (T) -> A,
                                         @ViewBuilder message: @escaping (T) -> M) -> some View {
        modifier(RipulAlertPresentingModifier(kind: .alert, title: Text(titleKey), isPresented: isPresented,
                                              data: data, actions: actions, message: message))
    }

    @_disfavoredOverload
    func ripulAlert<S: StringProtocol, A: View, M: View, T>(_ title: S, isPresented: Binding<Bool>,
                                                            presenting data: T?,
                                                            @ViewBuilder actions: @escaping (T) -> A,
                                                            @ViewBuilder message: @escaping (T) -> M) -> some View {
        modifier(RipulAlertPresentingModifier(kind: .alert, title: Text(title), isPresented: isPresented,
                                              data: data, actions: actions, message: message))
    }

    // MARK: Confirmation dialogs

    func ripulConfirmationDialog<A: View>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>,
                                          titleVisibility: Visibility = .automatic,
                                          @ViewBuilder actions: () -> A) -> some View {
        modifier(RipulAlertModifier<A, EmptyView>(kind: .dialog(titleVisibility), title: Text(titleKey),
                                                  isPresented: isPresented, actions: actions(), message: nil))
    }

    @_disfavoredOverload
    func ripulConfirmationDialog<S: StringProtocol, A: View>(_ title: S, isPresented: Binding<Bool>,
                                                             titleVisibility: Visibility = .automatic,
                                                             @ViewBuilder actions: () -> A) -> some View {
        modifier(RipulAlertModifier<A, EmptyView>(kind: .dialog(titleVisibility), title: Text(title),
                                                  isPresented: isPresented, actions: actions(), message: nil))
    }

    func ripulConfirmationDialog<A: View>(_ title: Text, isPresented: Binding<Bool>,
                                          titleVisibility: Visibility = .automatic,
                                          @ViewBuilder actions: () -> A) -> some View {
        modifier(RipulAlertModifier<A, EmptyView>(kind: .dialog(titleVisibility), title: title,
                                                  isPresented: isPresented, actions: actions(), message: nil))
    }

    func ripulConfirmationDialog<A: View, M: View>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>,
                                                   titleVisibility: Visibility = .automatic,
                                                   @ViewBuilder actions: () -> A,
                                                   @ViewBuilder message: () -> M) -> some View {
        modifier(RipulAlertModifier(kind: .dialog(titleVisibility), title: Text(titleKey), isPresented: isPresented,
                                    actions: actions(), message: message()))
    }

    @_disfavoredOverload
    func ripulConfirmationDialog<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>,
                                                                      titleVisibility: Visibility = .automatic,
                                                                      @ViewBuilder actions: () -> A,
                                                                      @ViewBuilder message: () -> M) -> some View {
        modifier(RipulAlertModifier(kind: .dialog(titleVisibility), title: Text(title), isPresented: isPresented,
                                    actions: actions(), message: message()))
    }

    func ripulConfirmationDialog<A: View, M: View>(_ title: Text, isPresented: Binding<Bool>,
                                                   titleVisibility: Visibility = .automatic,
                                                   @ViewBuilder actions: () -> A,
                                                   @ViewBuilder message: () -> M) -> some View {
        modifier(RipulAlertModifier(kind: .dialog(titleVisibility), title: title, isPresented: isPresented,
                                    actions: actions(), message: message()))
    }

    func ripulConfirmationDialog<A: View, T>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>,
                                             titleVisibility: Visibility = .automatic, presenting data: T?,
                                             @ViewBuilder actions: @escaping (T) -> A) -> some View {
        modifier(RipulAlertPresentingModifier<A, EmptyView, T>(kind: .dialog(titleVisibility), title: Text(titleKey),
                                                               isPresented: isPresented, data: data,
                                                               actions: actions, message: nil))
    }

    @_disfavoredOverload
    func ripulConfirmationDialog<S: StringProtocol, A: View, T>(_ title: S, isPresented: Binding<Bool>,
                                                                titleVisibility: Visibility = .automatic,
                                                                presenting data: T?,
                                                                @ViewBuilder actions: @escaping (T) -> A) -> some View {
        modifier(RipulAlertPresentingModifier<A, EmptyView, T>(kind: .dialog(titleVisibility), title: Text(title),
                                                               isPresented: isPresented, data: data,
                                                               actions: actions, message: nil))
    }

    func ripulConfirmationDialog<A: View, M: View, T>(_ titleKey: LocalizedStringKey, isPresented: Binding<Bool>,
                                                      titleVisibility: Visibility = .automatic, presenting data: T?,
                                                      @ViewBuilder actions: @escaping (T) -> A,
                                                      @ViewBuilder message: @escaping (T) -> M) -> some View {
        modifier(RipulAlertPresentingModifier(kind: .dialog(titleVisibility), title: Text(titleKey),
                                              isPresented: isPresented, data: data, actions: actions, message: message))
    }

    @_disfavoredOverload
    func ripulConfirmationDialog<S: StringProtocol, A: View, M: View, T>(_ title: S, isPresented: Binding<Bool>,
                                                                         titleVisibility: Visibility = .automatic,
                                                                         presenting data: T?,
                                                                         @ViewBuilder actions: @escaping (T) -> A,
                                                                         @ViewBuilder message: @escaping (T) -> M) -> some View {
        modifier(RipulAlertPresentingModifier(kind: .dialog(titleVisibility), title: Text(title),
                                              isPresented: isPresented, data: data, actions: actions, message: message))
    }
}

/// An alert or dialog with its buttons built already, as SwiftUI's own take them.
private struct RipulAlertModifier<A: View, M: View>: ViewModifier {
    @Environment(\.ripulPointerMenuPresenter) private var presenter
    @Environment(\.ripulAlertTint) private var tint
    @State private var id = UUID()
    let kind: RipulAlertKind
    let title: Text
    let isPresented: Binding<Bool>
    let actions: A
    let message: M?

    func body(content: Content) -> some View {
        if let presenter {
            content.modifier(RipulPointerAlertPresentation(presenter: presenter, isDialog: kind.isDialog, id: id,
                                                           shown: isPresented.wrappedValue,
                                                           dismiss: { isPresented.wrappedValue = false }) {
                RipulPointerAlertPanel(kind: kind, title: title, actions: actions, message: message) {
                    isPresented.wrappedValue = false
                }
            })
        } else {
            switch kind {
            case .alert:
                if let tint { content.background { alert(on: Color.clear).tint(tint) } } else { alert(on: content) }
            case .dialog(let visibility):
                content.background {
                    if isPresented.wrappedValue {
                        RipulDeferredConfirmationDialog(title: title, visibility: visibility,
                                                        isPresented: isPresented, actions: actions, message: message)
                            .modifier(RipulAlertTint(tint: tint))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func alert<V: View>(on host: V) -> some View {
        if let message {
            host.alert(title, isPresented: isPresented) { actions } message: { message }
        } else {
            host.alert(title, isPresented: isPresented) { actions }
        }
    }
}

/// An alert or dialog about `data`, shown while there is some.
private struct RipulAlertPresentingModifier<A: View, M: View, T>: ViewModifier {
    @Environment(\.ripulPointerMenuPresenter) private var presenter
    @Environment(\.ripulAlertTint) private var tint
    @State private var id = UUID()
    let kind: RipulAlertKind
    let title: Text
    let isPresented: Binding<Bool>
    let data: T?
    let actions: (T) -> A
    let message: ((T) -> M)?

    func body(content: Content) -> some View {
        if let presenter {
            content.modifier(RipulPointerAlertPresentation(presenter: presenter, isDialog: kind.isDialog, id: id,
                                                           shown: isPresented.wrappedValue && data != nil,
                                                           dismiss: { isPresented.wrappedValue = false }) {
                if let data {
                    RipulPointerAlertPanel(kind: kind, title: title, actions: actions(data), message: message?(data)) {
                        isPresented.wrappedValue = false
                    }
                }
            })
        } else {
            switch kind {
            case .alert:
                if let tint { content.background { alert(on: Color.clear).tint(tint) } } else { alert(on: content) }
            case .dialog(let visibility):
                content.background {
                    if isPresented.wrappedValue, let data {
                        RipulDeferredConfirmationDialog(title: title, visibility: visibility,
                                                        isPresented: isPresented,
                                                        actions: actions(data),
                                                        message: message?(data))
                            .modifier(RipulAlertTint(tint: tint))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func alert<V: View>(on host: V) -> some View {
        if let message {
            host.alert(title, isPresented: isPresented, presenting: data, actions: actions, message: message)
        } else {
            host.alert(title, isPresented: isPresented, presenting: data, actions: actions)
        }
    }
}

/// Hosts SwiftUI's `confirmationDialog` only while presented so idle screens and
/// offscreen/culled lists do not run `MakeConfirmationDialog.updateValue()` on
/// every layout/preference pass.
private struct RipulDeferredConfirmationDialog<A: View, M: View>: View {
    let title: Text
    let visibility: Visibility
    @Binding var isPresented: Bool
    let actions: A
    let message: M?
    @State private var active = false

    var body: some View {
        dialogHost
            .onAppear { active = true }
            .onChange(of: active) { _, now in
                if !now, isPresented { isPresented = false }
            }
            .onChange(of: isPresented) { _, now in
                if !now, active { active = false }
            }
    }

    @ViewBuilder
    private var dialogHost: some View {
        if let message {
            // scroll-ok: RipulDeferredConfirmationDialog wrapper implementation
            Color.clear.confirmationDialog(title, isPresented: $active, titleVisibility: visibility) {
                actions
            } message: {
                message
            }
        } else {
            // scroll-ok: RipulDeferredConfirmationDialog wrapper implementation
            Color.clear.confirmationDialog(title, isPresented: $active, titleVisibility: visibility) {
                actions
            }
        }
    }
}

/// Puts the panel up through the presenter while `shown`, and takes it down after.
private struct RipulPointerAlertPresentation<Panel: View>: ViewModifier {
    let presenter: RipulPointerMenuPresenter
    let isDialog: Bool
    let id: UUID
    let shown: Bool
    let dismiss: () -> Void
    @ViewBuilder let panel: () -> Panel

    func body(content: Content) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if let phone = presenter.phone {
            let isUp = Binding(get: { shown }, set: { if !$0 { dismiss() } })
            content.background {
                if isDialog { CmsPopoverOnPhone(isPresented: isUp, layer: phone, inside: panel) } else { RipulPhoneSheetOpener(isPresented: isUp, layer: phone, stance: .alert, onDismiss: nil, inside: panel) }
            }
        } else {
            drawn(content)
        }
        #else
        drawn(content)
        #endif
    }

    private func drawn(_ content: Content) -> some View {
        content
            .onChange(of: shown, initial: true) { _, shown in
                presenter.alert(shown ? AnyView(panel()) : nil, id: id, dismiss: dismiss)
            }
            .onDisappear {
                if shown { presenter.alert(nil, id: id) }
            }
    }
}

/// An alert's title, message and buttons, drawn with SwiftUI's own buttons so a pointer's click
/// presses them. Every button closes it after its action, as an alert's do; with none, there is
/// an OK, and a dialog with no cancel button gets one, as iOS gives them.
private struct RipulPointerAlertPanel<A: View, M: View>: View {
    let kind: RipulAlertKind
    let title: Text
    let actions: A
    let message: M?
    let dismiss: () -> Void
    @State private var hasCancel = false

    private var showsTitle: Bool {
        if case .dialog(let visibility) = kind { return visibility != .hidden }
        return true
    }

    private var isDialog: Bool {
        if case .dialog = kind { return true }
        return false
    }

    @Environment(\.ripulPointerMenuPresenter) private var presenter

    var body: some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if presenter?.phone != nil {
            RipulPhoneAlertPanel(isDialog: isDialog, title: showsTitle ? title : nil, actions: actions, message: message, dismiss: dismiss)
        } else {
            drawn
        }
        #else
        drawn
        #endif
    }

    private var drawn: some View {
        VStack(spacing: 16) {
            if showsTitle {
                title
                    .font(.ripul(.headline))
                    .multilineTextAlignment(.center)
            }
            if let message {
                message
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 8) {
                actions
                if A.self == EmptyView.self {
                    Button("OK") {}
                }
                if isDialog && !hasCancel {
                    Button("Cancel", role: .cancel) {}
                }
            }
            .buttonStyle(RipulPointerAlertButtonStyle(dismiss: dismiss))
        }
        .padding(24)
        .frame(width: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onPreferenceChange(RipulAlertHasCancelKey.self) { hasCancel = $0 }
    }
}

/// Each of the panel's buttons: its own action, then the panel closes.
private struct RipulPointerAlertButtonStyle: PrimitiveButtonStyle {
    let dismiss: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) {
            configuration.trigger()
            dismiss()
        } label: {
            configuration.label
                .font(.ripul(configuration.role == .cancel ? .headline : .body))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .preference(key: RipulAlertHasCancelKey.self, value: configuration.role == .cancel)
    }
}

private struct RipulAlertHasCancelKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}
