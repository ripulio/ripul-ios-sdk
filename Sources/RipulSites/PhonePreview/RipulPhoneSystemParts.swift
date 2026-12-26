#if targetEnvironment(macCatalyst)
import ObjectiveC
import UIKit
import RipulAgentCore

/// Makes iOS draw its own parts inside a phone preview: popovers, sheets, the tab bar and wheels.
///
/// A Mac Catalyst app is given the Mac's instead: a popover and a sheet open as Mac windows outside
/// the phone, a tab bar goes to the window's title bar, and a wheel stops the app. iOS's own code for
/// each is still in UIKit, behind a question it asks itself. These answer the question for a view in
/// a `RipulPhoneWindow` and leave every other answer as it was.
///
/// The questions are private methods, so this is compiled into developer builds only, as the Mac app
/// is (Peter, 22 December 2026: the Mac app never goes to the App Store). Each is looked up by name
/// first: on a macOS that has renamed one, that part is the Mac's again and nothing breaks.
/// `missing` names them, and the preview says so.
@MainActor
enum RipulPhoneSystemParts {
    /// The parts this macOS no longer lets a preview draw as an iPhone does, in a person's words.
    private(set) static var missing: [String] = []
    private static var isInstalled = false

    static func install() {
        guard !isInstalled else { return }
        isInstalled = true
        #if DEBUG || RIPUL_DEVELOPER_BUILD
        keepIdiomInside()
        seatTabBars()
        if !keepPopoversInside() { missing.append("popovers") }
        if !keepSheetsInside() { missing.append("sheets") }
        if !putTabBarAtTheBottom() { missing.append("the tab bar") }
        if !CmsMacWheels.work { missing.append("time and number wheels") }
        #else
        missing = ["popovers", "sheets", "the tab bar", "time and number wheels"]
        #endif
    }

    #if DEBUG || RIPUL_DEVELOPER_BUILD
    /// SwiftUI passes a child controller its own idea of the device, the Mac, along with anything it
    /// overrides (a site that is always light, say). UIKit never lets a device be changed that way:
    /// it stops the app when the two differ, as they do inside a phone. So the device is left out,
    /// and the child keeps the one it is in.
    private static func keepIdiomInside() {
        let name = #selector(UIViewController.setOverrideTraitCollection(_:forChild:))
        guard let method = class_getInstanceMethod(UIViewController.self, name) else { return }
        typealias Function = @convention(c) (AnyObject, Selector, UITraitCollection?, UIViewController) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
        let replacement: @convention(block) (AnyObject, UITraitCollection?, UIViewController) -> Void = { me, traits, child in
            original(me, name, traits?.modifyingTraits { $0.userInterfaceIdiom = .unspecified }, child)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }

    /// Each tab bar controller in a phone is seated once it has laid itself out
    /// (`RipulPhoneWindow.seat`).
    private static func seatTabBars() {
        let name = #selector(UIViewController.viewDidLayoutSubviews)
        guard let method = class_getInstanceMethod(UITabBarController.self, name) else { return }
        typealias Function = @convention(c) (AnyObject, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
        let replacement: @convention(block) (UITabBarController) -> Void = { tabs in
            original(tabs, name)
            (tabs.viewIfLoaded?.window as? RipulPhoneWindow)?.seat(tabs)
        }
        // Its own, so every other controller keeps the one it had.
        if !class_addMethod(UITabBarController.self, name, imp_implementationWithBlock(replacement), method_getTypeEncoding(method)) {
            method_setImplementation(method, imp_implementationWithBlock(replacement))
        }
    }

    /// iOS asks which Mac popover stands in for one of its own. None does, inside a phone.
    private static func keepPopoversInside() -> Bool {
        let name = NSSelectorFromString("_platformHostManagerForController:")
        guard let method = class_getClassMethod(UIPopoverPresentationController.self, name) else { return false }
        typealias Function = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<AnyObject>?
        let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
        let replacement: @convention(block) (AnyObject, AnyObject) -> AnyObject? = { me, controller in
            guard let popover = controller as? UIPopoverPresentationController, isInPhone(popover) else {
                return original(me, name, controller)?.takeUnretainedValue()
            }
            // An iPhone's margin to the edge of the screen. A Mac's is wider, which moves and
            // narrows a popover near the side (held to an iPhone by the placements in
            // Tests/PhonePreview).
            if popover.popoverLayoutMargins == .zero {
                popover.popoverLayoutMargins = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
            }
            return nil
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
        return true
    }

    /// iOS asks whether what opens may be a window of its own. Not from inside a phone.
    private static func keepSheetsInside() -> Bool {
        let name = NSSelectorFromString("_canPresentInSeparateScene")
        guard class_getInstanceMethod(UIPresentationController.self, name) != nil else { return false }
        typealias Function = @convention(c) (AnyObject, Selector) -> Bool
        let kinds: [AnyClass] = [UIPresentationController.self, UISheetPresentationController.self, UIPopoverPresentationController.self]
            + ["_UIFormSheetPresentationController", "_UIPageSheetPresentationController", "_UIFullscreenPresentationController",
               "_UIOverFullscreenPresentationController", "_UIAlertControllerPresentationController"].compactMap(NSClassFromString)
        for kind in kinds {
            guard let method = class_getInstanceMethod(kind, name) else { continue }
            // One that only inherits it is answered by the class it inherits from.
            if let parent = class_getSuperclass(kind), class_getInstanceMethod(parent, name) == method { continue }
            let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
            let replacement: @convention(block) (AnyObject) -> Bool = { me in
                if let presentation = me as? UIPresentationController, isInPhone(presentation) { return false }
                return original(me, name)
            }
            method_setImplementation(method, imp_implementationWithBlock(replacement))
        }
        return true
    }

    /// The tab bar chooses its look from the kind of device. An iPhone's, inside a phone.
    private static func putTabBarAtTheBottom() -> Bool {
        let name = NSSelectorFromString("_updateVisualStyleForTraitCollection:")
        guard let method = class_getInstanceMethod(UITabBarController.self, name) else { return false }
        typealias Function = @convention(c) (AnyObject, Selector, UITraitCollection) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
        let replacement: @convention(block) (AnyObject, UITraitCollection) -> Void = { me, traits in
            guard traits.isInRipulPhonePreview else { return original(me, name, traits) }
            original(me, name, traits.modifyingTraits { $0.userInterfaceIdiom = .phone })
            // A tab bar controller chooses once before it is in a window, so it starts as the Mac's,
            // which hides its bar and never shows it again.
            if #available(iOS 18, *), let tabs = me as? UITabBarController, tabs.tabBar.isHidden, !tabs.isTabBarHidden {
                tabs.setTabBarHidden(true, animated: false)
                tabs.setTabBarHidden(false, animated: false)
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
        return true
    }

    private static func isInPhone(_ presentation: UIPresentationController) -> Bool {
        if let popover = presentation as? UIPopoverPresentationController,
           let source = popover.sourceView ?? (popover.sourceItem as? UIView) {
            return source.window is RipulPhoneWindow
        }
        let presenters = [presentation.presentingViewController, presentation.presentedViewController.presentingViewController]
        return presenters.contains { $0?.viewIfLoaded?.window is RipulPhoneWindow }
    }
    #endif
}
#endif
