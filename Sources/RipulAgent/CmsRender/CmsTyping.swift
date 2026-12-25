#if os(iOS)
import SwiftUI

/// How a form's text is typed: on the keyboard for what its `validation.format` says it is, with what the phone can
/// offer to fill it in with (an address, a number, the code from a text).
struct CmsTyping: Equatable {
    var keyboard = UIKeyboardType.default
    var offers: UITextContentType?

    init(format: String?, integer: Bool = false, decimal: Bool = false) {
        switch format {
        case _ where integer: keyboard = .numberPad
        case _ where decimal: keyboard = .decimalPad
        case "email": (keyboard, offers) = (.emailAddress, .emailAddress)
        case "url": (keyboard, offers) = (.URL, .URL)
        case "phone": (keyboard, offers) = (.phonePad, .telephoneNumber)
        case "code": (keyboard, offers) = (.numberPad, .oneTimeCode)
        case "digits": keyboard = .numbersAndPunctuation
        case "amount", "rate": keyboard = .decimalPad
        default: break
        }
    }

    /// What the keyboard makes a capital by itself: the start of a sentence, or of nothing in text that says what it is. A
    /// reference is all capitals.
    static func capitals(_ format: String?) -> TextInputAutocapitalization { format == nil ? .sentences : format == "reference" ? .characters : .never }

    init(_ input: CmsActionInputDef) {
        self.init(format: input.validation?.format, integer: input.type == "integer", decimal: input.usesDecimalPad)
    }
}

/// An amount of money has its pennies once it is typed: 12.5 becomes 12.50 as the field is left, and 1,250 becomes 1250.00,
/// so that a wrong reading is seen before it is saved.
private struct CmsAmountTyped: ViewModifier {
    let format: String?
    @Binding var text: String
    @FocusState private var typing: Bool

    func body(content: Content) -> some View {
        content.focused($typing).onChange(of: typing) { _, typing in
            guard !typing else { return }
            let shown = CmsActionForm.shownAmount(text, format: format)
            if shown != text { text = shown }
        }
    }
}

extension View {
    func cmsTyping(_ typing: CmsTyping) -> some View {
        numberPad(typing.keyboard).textContentType(typing.offers)
    }

    /// For a text field whose `format` may be an amount.
    @ViewBuilder func cmsAmount(_ format: String?, text: Binding<String>) -> some View {
        if format.flatMap(CmsTypedAmount.Kind.init) != nil { modifier(CmsAmountTyped(format: format, text: text)) } else { self }
    }
}
#endif
