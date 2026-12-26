#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI
import RipulThemeKit
import RipulUI

/// The way back from a phone that fills the screen. It is dragged out of the way of what is under it, to either side.
struct SiteShrinker: View {
    let room: CGSize
    let shrink: () -> Void
    /// How far down it stands, of all there is, and on which side. Half way down there is least of an app to press.
    @State private var height: CGFloat = 0.5
    @State private var isLeading = false
    @GestureState private var pull = CGSize.zero

    var body: some View {
        Image(systemName: "arrow.down.right.and.arrow.up.left").font(.ripul(SiteText.label, weight: .bold)).foregroundStyle(.ripul(.text))
            .frame(width: 46, height: 46)
            .ripulGlassCapsule()
            .contentShape(Circle())
            // The page under it would take its taps from it.
            .background { SiteAppSolid() }
            .onTapGesture(perform: shrink)
            .gesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .updating($pull) { drag, pull, _ in pull = drag.translation }
                    .onEnded { drag in
                        withAnimation(.snappy) {
                            height = min(0.88, max(0.12, height + drag.predictedEndTranslation.height / max(1, room.height)))
                            isLeading = drag.predictedEndLocation.x < room.width / 2
                        }
                    }
            )
            .offset(pull)
            .position(x: isLeading ? 34 : room.width - 34, y: room.height * height)
            .accessibilityElement()
            .accessibilityLabel("Make It Smaller")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, shrink)
            .accessibilityIdentifier("Sites.phone.shrink")
    }
}
#endif
