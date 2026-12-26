#if targetEnvironment(macCatalyst)
import UIKit
import RipulAgentCore

/// Says when something of the app's own has opened over the page the phones stand on. A phone is a
/// window in front of the app's, so whatever opens inside the app's own window (New Chat's card, a
/// full-screen page) would come up behind it: the phone steps aside until it has gone. A Mac's sheet
/// is a window too, in front of both, and needs none of this.
@MainActor
final class RipulPhoneCover {
    private(set) var isCovered = false
    private var observer: CFRunLoopObserver?

    /// Looked at as each turn of the run loop ends. Nothing opens without one, and while nothing
    /// happens nothing is looked at.
    init(over view: UIView, changed: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [weak self, weak view] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = view?.window.map(Self.isCovered) ?? false
                guard now != self.isCovered else { return }
                self.isCovered = now
                changed()
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    deinit { if let observer { CFRunLoopObserverInvalidate(observer) } }

    private static func isCovered(_ window: UIWindow) -> Bool {
        var page = window.rootViewController
        while let next = page?.presentedViewController {
            if next.viewIfLoaded?.window === window { return true }
            page = next
        }
        return false
    }
}
#endif
