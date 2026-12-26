import SwiftUI

extension EnvironmentValues {
    /// Whether a CMS page here is handed its touches without SwiftUI being asked what is under the finger
    /// (`CoastScrollTouchFastPath`).
    ///
    /// Ripul's own app alone says so. Asking there took 21 to 29 ms of a touch, nearly all of it the rest of the app updating.
    /// In a site's app it takes a third of a millisecond, no longer than the shortcut does, and iOS gets it right.
    public var touchShortcut: Bool {
        get { self[TouchShortcut.self] }
        set { self[TouchShortcut.self] = newValue }
    }
}

private struct TouchShortcut: EnvironmentKey { static let defaultValue = false }
