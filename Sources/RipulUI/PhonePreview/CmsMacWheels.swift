#if targetEnvironment(macCatalyst)
import UIKit

/// Whether a Mac app with the Mac's own look may draw iOS's wheels, which it is refused unless told
/// it may. UIKit has no answer per window for this one, so it holds for the whole app, where a wheel
/// used to stop it. A form in the app itself needs it as much as one on a phone in a preview.
@MainActor
package enum CmsMacWheels {
    /// Asking makes it so, once.
    package static let work: Bool = {
        #if DEBUG || RIPUL_DEVELOPER_BUILD
        let name = NSSelectorFromString("_setAllowsUnsupportedMacIdiomBehavior:")
        guard let method = class_getClassMethod(UIPickerView.self, name) else { return false }
        typealias Function = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Function.self)(UIPickerView.self, name, true)
        return true
        #else
        return false
        #endif
    }()
}
#endif
