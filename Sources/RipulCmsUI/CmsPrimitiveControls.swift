import SwiftUI

// What a layout holds that a person types in, steps or picks a colour with (cmsPrimitives.ts: textField, stepper and
// colorWell). Each says what it now has through its node's `onChange`, as `{value}`, and shows what comes back.

/// Runs one of a control's actions with what it says.
typealias CmsControlSay = (_ action: CmsJSON?, _ said: [String: String]) -> Void

/// Tells what was set elsewhere from what was said here coming back: the echo of a letter ago must not take back the
/// one typed since.
package struct CmsEcho {
    package private(set) var said: [String] = []

    package init() {}

    package mutating func say(_ words: String) { said = said.suffix(20) + [words] }

    package mutating func isNews(_ now: String) -> Bool {
        guard let echo = said.lastIndex(of: now) else { said = []; return true }
        said.removeSubrange(...echo)
        return false
    }
}

/// A box to type in, as plain as the words beside it.
struct CmsTextFieldControl: View {
    let node: CmsPrimitive
    let theme: CmsPortalTheme
    let color: Color
    /// Nil: the system's grey.
    let hint: Color?
    let say: CmsControlSay
    @State private var typed: String
    @State private var echo = CmsEcho()
    @FocusState private var isTyping: Bool

    init(node: CmsPrimitive, theme: CmsPortalTheme, color: Color, hint: Color?, say: @escaping CmsControlSay) {
        (self.node, self.theme, self.color, self.hint, self.say) = (node, theme, color, hint, say)
        _typed = State(initialValue: node.text ?? "")
    }

    private var now: String { node.text ?? "" }
    /// Not prose: nothing in it is put right by itself.
    private var isPlain: Bool { node.input != nil }

    var body: some View {
        field
            .textFieldStyle(.plain)
            .modifier(CmsPrimitiveFont(theme: theme, style: node.style ?? "body", weight: node.weight, isCode: node.fontFamily == "code" || node.input == "code"))
            .foregroundStyle(color)
            .multilineTextAlignment(node.align == "center" ? .center : node.align == "trailing" ? .trailing : .leading)
            .autocorrectionDisabled(isPlain)
            #if os(iOS)
            .textInputAutocapitalization(isPlain ? .never : .sentences)
            .keyboardType(keyboard)
            // The key that would close it makes a new line instead, or isn't there.
            .keyboardDoneButton(when: isTyping && (node.lines != nil || node.input == "phone")) { isTyping = false }
            #endif
            .focused($isTyping)
            .disabled(node.disabled)
            // The words are a thin line in it, and a finger lands anywhere on it.
            .frame(maxWidth: node.width == .fill ? .infinity : nil)
            .contentShape(Rectangle())
            .onTapGesture { isTyping = true }
            .accessibilityLabel(Text(verbatim: node.label ?? node.placeholder ?? ""))
            .accessibilityIdentifier(node.testId ?? "CmsPrimitive.textField")
            .onChange(of: typed) { _, words in if !node.commitsAtEnd { use(words) } }
            .onChange(of: now) { _, now in if echo.isNews(now) { typed = now } }
            .onChange(of: isTyping) { _, isTyping in
                if !isTyping, node.commitsAtEnd {
                    use(typed)
                    if node.onChange?.objectValue?.object("open")?.string("host") != nil { settle() }
                }
                say(node.onFocus, ["focused": isTyping ? "true" : "false"])
            }
            .onChange(of: node.isFocused, initial: true) { _, isAsked in if isAsked { isTyping = true } }
    }

    @ViewBuilder
    private var field: some View {
        let words = node.placeholder ?? "", prompt = hint.map { Text(verbatim: words).foregroundStyle($0) }
        if let lines = node.lines {
            TextField(words, text: $typed, prompt: prompt, axis: .vertical).lineLimit(1...lines)
        } else {
            TextField(words, text: $typed, prompt: prompt).onSubmit { isTyping = false }
        }
    }

    #if os(iOS)
    private var keyboard: UIKeyboardType {
        switch node.input {
        case "number": .numbersAndPunctuation
        case "url": .URL
        case "email": .emailAddress
        case "phone": .phonePad
        default: .default
        }
    }
    #endif

    private func use(_ words: String) {
        guard words != echo.said.last ?? now else { return }
        echo.say(words)
        say(node.onChange, ["value": words])
    }

    /// The app around the page answers at once: what it didn't take is put back as it was.
    private func settle() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !isTyping, !echo.said.isEmpty else { return }
            echo = CmsEcho()
            typed = now
        }
    }
}

/// The system's plus and minus.
struct CmsStepperControl: View {
    let node: CmsPrimitive
    let say: CmsControlSay

    var body: some View {
        Stepper(node.label ?? "", onIncrement: press(1), onDecrement: press(-1))
            .labelsHidden()
            .fixedSize()
            .disabled(node.disabled)
    }

    /// Nil at an end, where the button is off.
    private func press(_ presses: Double) -> (() -> Void)? {
        let next = node.stepped(by: presses)
        guard next != node.number else { return nil }
        return { say(node.onChange, ["value": CmsPrimitives.text(.number(next))]) }
    }
}

/// The colour now, and the system's own picker behind it.
struct CmsColorWellControl: View {
    let node: CmsPrimitive
    let say: CmsControlSay
    /// As it was picked, to more places than it is written in: read back, a grey has lost which colour it was a shade of.
    @State private var picked: Color?
    @State private var echo = CmsEcho()

    var body: some View {
        ColorPicker(node.label ?? "Colour", selection: Binding(
            get: { picked ?? CmsCss.color(node.text) ?? .white }, // theme-exempt: what the picker opens on when no colour is set
            set: { colour in
                let hex = CmsHex.of(colour)
                picked = colour
                echo.say(hex)
                say(node.onChange, ["value": hex])
            }
        ), supportsOpacity: node.alpha)
            .labelsHidden()
            .disabled(node.disabled)
            .onChange(of: node.text) { _, now in if echo.isNews(now ?? "") { picked = nil } }
    }
}

package enum CmsHex {
    /// #RRGGBB, or #RRGGBBAA when it can be seen through.
    package static func of(_ color: Color) -> String {
        let parts = color.resolve(in: EnvironmentValues())
        func two(_ part: Float) -> String { String(format: "%02X", Int((min(max(part, 0), 1) * 255).rounded())) }
        return "#" + two(parts.red) + two(parts.green) + two(parts.blue) + (parts.opacity > 0.995 ? "" : two(parts.opacity))
    }
}

#if canImport(UIKit)
/// A dot of a colour, for a menu, which draws every icon in one ink unless it is told otherwise.
enum CmsMenuDot {
    static func image(_ colour: Color, isChosen: Bool) -> UIImage {
        let size = CGSize(width: 22, height: 22)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let dot = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1))
            UIColor(colour).setFill()
            dot.fill()
            // One as pale as the menu has an edge.
            UIColor.ripul(.separator).setStroke()
            dot.stroke()
            if isChosen { UIImage(systemName: "checkmark")?.withTintColor(.white).draw(in: CGRect(x: 5, y: 6, width: 12, height: 10)) } // theme-exempt: a tick on the site's own colour
        }
        .withRenderingMode(.alwaysOriginal)
    }
}
#endif
