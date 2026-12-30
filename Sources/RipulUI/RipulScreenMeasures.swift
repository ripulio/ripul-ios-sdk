import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Measures of the real screen, for what is drawn to its pixels or its width.
package enum RipulScreenMeasures {
    /// One point in physical pixels: `1 / displayScale` is the hairline iOS draws its separators with.
    package static var displayScale: CGFloat {
        #if os(iOS)
        UITraitCollection.current.displayScale > 0 ? UITraitCollection.current.displayScale : 2
        #else
        2
        #endif
    }

    /// The window's width, the `vw` a phone's browser measures sizes against. A view reads
    /// `\.cmsViewportWidth`, which knows about a phone in a preview.
    @MainActor
    package static var viewportWidth: CGFloat {
        #if os(iOS)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.windows.first?.bounds.width ?? scene?.screen.bounds.width ?? 390
        #else
        return 390
        #endif
    }

    /// The window's height, the `vh`/`dvh` a phone's browser measures sizes against. A view reads
    /// `\.cmsViewportHeight`, which knows about a phone in a preview.
    @MainActor
    package static var viewportHeight: CGFloat {
        #if os(iOS)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.windows.first?.bounds.height ?? scene?.screen.bounds.height ?? 844
        #else
        return 844
        #endif
    }
}
