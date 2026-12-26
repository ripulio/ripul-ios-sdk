import SwiftUI

public extension View {
    /// Suppresses iOS 26+ automatic scroll-edge blur backdrops under custom top/bottom bars.
    @ViewBuilder
    func ripulHideScrollEdgeEffects() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
