import Foundation

/// A number box that holds only a zero gives way to what is typed.
enum NumberBox {
    /// "0", "0.00" and "0,00": nobody's figure yet. Tapped, the caret went where the finger did, and 25 typed before it was 250.00.
    static func holdsOnlyZero(_ text: String?) -> Bool {
        guard let text = text?.trimmingCharacters(in: .whitespaces), text.contains("0") else { return false }
        return text.allSatisfy { "0.,".contains($0) }
    }
}

#if os(iOS)
import SwiftUI

public extension View {
    /// A Done button above the keyboard, declared only while `focused` is true.
    ///
    /// SwiftUI puts every `.keyboard` toolbar in the window into the one bar
    /// above whichever field has focus: toolbars in other hosting controllers,
    /// hidden ones (a question card scrolled away, a chat kept alive behind the
    /// one on screen) and an alert's text field included. Declared all the
    /// time, each adds its own Done, so on 23 October 2026 the rename alert had
    /// four. Pass the focus of the fields this button ends editing in;
    /// `check_keyboard_toolbars.py` refuses a `.keyboard` toolbar anywhere else.
    func keyboardDoneButton(when focused: Bool, action: @escaping () -> Void) -> some View {
        toolbar {
            if focused {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done", action: action)
                }
            }
        }
    }
}

extension View {
    /// `keyboardType`, with a Done above a number pad, which has no return key to finish with. A zero in it is chosen as the
    /// box is tapped, so what is typed takes its place, and it stays when nothing is.
    package func numberPad(_ type: UIKeyboardType) -> some View { modifier(NumberPad(type: type)) }
}

private struct NumberPad: ViewModifier {
    let type: UIKeyboardType
    @FocusState private var focused: Bool
    // perf-ok: no polling: iOS saying that typing has begun, heard only while a number box is on screen.
    private static let began = NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)

    func body(content: Content) -> some View {
        content
            .keyboardType(type)
            .focused($focused)
            .onReceive(Self.began) { began in
                guard type == .numberPad || type == .decimalPad, let box = began.object as? UITextField, NumberBox.holdsOnlyZero(box.text) else { return }
                // After the tap that began it has put the caret where it was. Each box on the page hears this: only the one typed in does it.
                DispatchQueue.main.async {
                    guard focused, box.isFirstResponder, NumberBox.holdsOnlyZero(box.text) else { return }
                    box.selectedTextRange = box.textRange(from: box.beginningOfDocument, to: box.endOfDocument)
                }
            }
            .keyboardDoneButton(when: focused && [.numberPad, .decimalPad, .phonePad].contains(type)) { focused = false }
    }
}
#endif
