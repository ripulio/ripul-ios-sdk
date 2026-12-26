import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Shared markers for runtime app-dev inspection tools.
public enum RipulInspection {
    /// The host app sets this as the `accessibilityIdentifier` on its dev-assistant
    /// overlay `UIWindow`. Inspection tools skip any window carrying it, so the
    /// agent always sees the HOST app's screen — never the assistant floating over it.
    public static let excludedOverlayWindowIdentifier = "ripul.devAssistant.overlay"
}
