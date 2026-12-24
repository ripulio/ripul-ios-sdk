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
        default: break
        }
    }

    init(_ input: CmsActionInputDef) {
        self.init(format: input.validation?.format, integer: input.type == "integer", decimal: input.usesDecimalPad)
    }
}

extension View {
    func cmsTyping(_ typing: CmsTyping) -> some View {
        numberPad(typing.keyboard).textContentType(typing.offers)
    }
}
#endif
