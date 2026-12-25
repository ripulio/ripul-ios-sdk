import SwiftUI

extension EnvironmentValues {
    /// Something stands over the app's pages here, as one of iOS's sheets does. In the dark iOS draws its own colours
    /// lighter there, and a page in the app's colours does the same: a card on a sheet would otherwise be as black as the
    /// sheet. A sheet says so by itself. An app says it of a panel of its own.
    public var cmsIsRaised: Bool {
        get { self[CmsRaisedKey.self] }
        set { self[CmsRaisedKey.self] = newValue }
    }
}

#if canImport(UIKit)
import UIKit

private struct CmsRaisedKey: UITraitBridgedEnvironmentKey {
    static let defaultValue = false
    static func read(from traits: UITraitCollection) -> Bool { traits.userInterfaceLevel == .elevated }
    static func write(to traits: inout any UIMutableTraits, value: Bool) { traits.userInterfaceLevel = value ? .elevated : .base }
}
#else
private struct CmsRaisedKey: EnvironmentKey {
    static let defaultValue = false
}
#endif
