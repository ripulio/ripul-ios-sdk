import SwiftUI

private struct RipulInPointerMenuKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// Inside the pointer's own menu (the app's MonitorDeskMode.swift sets it): a `RipulPicker`
    /// there shows its choices in line, as a picker inside a menu does.
    var ripulInPointerMenu: Bool {
        get { self[RipulInPointerMenuKey.self] }
        set { self[RipulInPointerMenuKey.self] = newValue }
    }
}

/// A `Picker` that a pointer the app draws itself can choose from as well as a finger.
///
/// A picker drawn as a menu (`.menu`, and the default in a form) opens on a touch only, as a
/// `Menu` does, so the monitor's cursor could not change one in a store build (Peter, 19
/// November 2026). Where a pointer drives the screen (`ripulPointerMenuPresenter`), this is the
/// same picker drawn inside a plain button, which a click presses, and its choices open in the
/// pointer's own menu as rows with a tick, built only then; choosing one closes it. Everywhere
/// else it is the system's picker, as before. Its initialisers are `Picker`'s. Not for a
/// segmented, inline or wheel picker, whose choices a click reaches already.
public struct RipulPicker<Label: View, SelectionValue: Hashable, Content: View>: View {
    @Environment(\.ripulPointerMenuPresenter) private var presenter
    @Environment(\.ripulInPointerMenu) private var inPointerMenu
    /// Where it is, so its choices open under it (`RipulMenu`'s anchor).
    @State private var anchor = RipulPointerMenuAnchor()
    private let selection: Binding<SelectionValue>
    private let content: () -> Content
    private let label: () -> Label
    private let title: Text?

    public init(selection: Binding<SelectionValue>, @ViewBuilder content: @escaping () -> Content,
                @ViewBuilder label: @escaping () -> Label) {
        self.selection = selection
        self.content = content
        self.label = label
        self.title = nil
    }

    fileprivate init(title: Text, selection: Binding<SelectionValue>,
                     content: @escaping () -> Content) where Label == Text {
        self.selection = selection
        self.content = content
        self.label = { title }
        self.title = title
    }

    public var body: some View {
        if inPointerMenu {
            // Inside the pointer's menu: its choices in line, as a picker inside a menu shows them.
            RipulMenuPicker(selection: selection, content: content, label: label)
        } else if let presenter, presenter.opensMenus {
            Button {
                presenter(AnyView(RipulMenuPicker(selection: selection, content: content, label: label)),
                          from: anchor.frame)
            } label: {
                // The picker as it looks, showing the choice made; the button takes the click.
                Picker(selection: selection, content: content, label: label)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title ?? Text(""))
            .modifier(RipulPointerMenuAnchorReader(anchor: anchor))
        } else {
            Picker(selection: selection, content: content, label: label)
        }
    }
}

public extension RipulPicker where Label == Text {
    init(_ titleKey: LocalizedStringKey, selection: Binding<SelectionValue>,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: Text(titleKey), selection: selection, content: content)
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>,
                            @ViewBuilder content: @escaping () -> Content) {
        self.init(title: Text(title), selection: selection, content: content)
    }
}

/// A picker inside a menu, its choices in line with a tick on the one chosen: the system's inline
/// picker in a `Menu`, and in the pointer's own menu (`ripulInPointerMenu`) the choices as that
/// menu's rows, which its cursor lights up and a click chooses. The pointer's menu is a stack of
/// rows, as the system's is, and an inline picker outside a list draws as a wheel (Peter, 20
/// November 2026: the menu drawn as a list looked nothing like a menu). Its initialisers are
/// `Picker`'s; it sets the inline style itself.
public struct RipulMenuPicker<Label: View, SelectionValue: Hashable, Content: View>: View {
    @Environment(\.ripulInPointerMenu) private var inPointerMenu
    private let selection: Binding<SelectionValue>
    private let content: () -> Content
    private let label: () -> Label

    public init(selection: Binding<SelectionValue>, @ViewBuilder content: @escaping () -> Content,
                @ViewBuilder label: @escaping () -> Label) {
        self.selection = selection
        self.content = content
        self.label = label
    }

    public var body: some View {
        if inPointerMenu {
            if #available(iOS 18.0, macOS 15.0, *) {
                RipulPointerMenuChoices(selection: selection, content: content(), label: label())
            } else {
                picker
            }
        } else {
            picker
        }
    }

    private var picker: some View {
        Picker(selection: selection, content: content, label: label)
            .pickerStyle(.inline)
    }
}

public extension RipulMenuPicker where Label == Text {
    init(_ titleKey: LocalizedStringKey, selection: Binding<SelectionValue>,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(selection: selection, content: content) { Text(titleKey) }
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>,
                            @ViewBuilder content: @escaping () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
    }
}

/// A picker's choices as rows of the pointer's menu: its name over them, as a menu names a group,
/// and each choice a button with a tick on the one chosen. Each choice's tag is read from the view
/// (`containerValues`), as the system's picker reads it.
@available(iOS 18.0, macOS 15.0, *)
private struct RipulPointerMenuChoices<SelectionValue: Hashable, Content: View, Label: View>: View {
    let selection: Binding<SelectionValue>
    let content: Content
    let label: Label
    /// The menu's rows' own inset, which grows with the text as theirs does.
    @ScaledMetric(relativeTo: .body) private var inset: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            label
                .font(.ripul(.footnote, weight: .semibold))
                .foregroundStyle(.ripul(.textSecondary))
                .lineLimit(1)
                .padding(.horizontal, inset)
                .padding(.top, inset / 2)
                .padding(.bottom, inset / 4)
                .accessibilityAddTraits(.isHeader)
            Group(subviews: content) { choices in
                ForEach(choices) { choice in
                    let tag = choice.containerValues.tag(for: SelectionValue.self)
                    let chosen = tag == selection.wrappedValue
                    Button {
                        if let tag { selection.wrappedValue = tag }
                    } label: {
                        HStack(spacing: inset / 1.5) {
                            Image(systemName: "checkmark")
                                .font(.ripul(.subheadline, weight: .semibold))
                                .opacity(chosen ? 1 : 0)
                                .accessibilityHidden(true)
                            choice
                        }
                    }
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
    }
}
