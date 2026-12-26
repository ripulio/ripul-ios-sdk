import SwiftUI

private struct CmsPanelFollowsTopCornersKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    package var cmsPanelFollowsTopCorners: Bool {
        get { self[CmsPanelFollowsTopCornersKey.self] }
        set { self[CmsPanelFollowsTopCornersKey.self] = newValue }
    }
}
