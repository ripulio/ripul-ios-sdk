import SwiftUI
#if canImport(UIKit)
import UIKit

/// The phone everything in a preview is drawn on: UIKit's code reads the trait, SwiftUI's the
/// `ripulPhone` environment value bridged from it, and both reach what opens over the page too.
/// It answers for one phone, so several can stand side by side.
package struct RipulPhoneTrait: UITraitDefinition {
    package static let defaultValue: RipulPhoneSetup? = nil
    package static let name = "RipulPhone"
    package static let identifier = "io.ripul.phone"
}

extension UITraitCollection {
    package var isInRipulPhonePreview: Bool { self[RipulPhoneTrait.self] != nil }
}

extension UIView {
    /// Several phones open in the same moment, which no device does, and a site's round tab button
    /// can be measured while its bar is still fading in. One more layout once it has settled has it
    /// measured again.
    package func settleTabBars() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            func look(_ view: UIView) {
                if view is UITabBar { view.setNeedsLayout(); view.subviews.forEach { $0.setNeedsLayout() } }
                view.subviews.forEach(look)
            }
            if let self { look(self) }
        }
    }
}

private struct RipulPhoneKey: UITraitBridgedEnvironmentKey {
    static let defaultValue: RipulPhoneSetup? = nil
    static func read(from traits: UITraitCollection) -> RipulPhoneSetup? { traits[RipulPhoneTrait.self] }
    static func write(to traits: inout UIMutableTraits, value: RipulPhoneSetup?) { traits[RipulPhoneTrait.self] = value }
}
#else
private struct RipulPhoneKey: EnvironmentKey { static let defaultValue: RipulPhoneSetup? = nil }
#endif

extension EnvironmentValues {
    /// The phone this is drawn on, inside a preview. Nil on a device, where the screen is the phone.
    public var ripulPhone: RipulPhoneSetup? {
        get { self[RipulPhoneKey.self] }
        set { self[RipulPhoneKey.self] = newValue }
    }

    /// True inside a phone preview. A view with a Mac branch uses it to draw the iPhone's instead.
    public var isInRipulPhonePreview: Bool { ripulPhone != nil }

    /// The width a site's sizes measure (`vw`): the preview's phone, else the window.
    package var cmsViewportWidth: CGFloat {
        if let phone = ripulPhone { return phone.size.width }
        // SwiftUI reads this on the main thread. If it ever didn't, a plain width beats stopping the app.
        return Thread.isMainThread ? MainActor.assumeIsolated { RipulScreenMeasures.viewportWidth } : 390
    }

    /// The height a site's sizes measure (`vh`/`dvh`): the preview's phone, else the window.
    package var cmsViewportHeight: CGFloat {
        if let phone = ripulPhone { return phone.size.height }
        return Thread.isMainThread ? MainActor.assumeIsolated { RipulScreenMeasures.viewportHeight } : 844
    }
}
